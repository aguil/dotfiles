# shellcheck shell=bash
# shellcheck disable=SC2034 # callers read these variables
# Splits a shell command line into the simple commands it runs, for agent hooks
# that look for a command and must not react to text that only mentions it.
#
# self-review-gate can block a command and visual-pr-hook only reminds, so a
# change here must not make the gate overlook a command.
#
# Callers set LC_ALL=C first: indexing is by byte, and slow in a UTF-8 locale.

# True when a simple command runs a shell, so its heredoc is a script, not text.
is_shell_command() {
  local words=() word
  read -r -a words <<<"$1" || true
  # Bash before 4.4 treats an empty array as unset, which set -u makes fatal.
  [ "${#words[@]}" -gt 0 ] || return 1
  for word in "${words[@]}"; do
    case "$word" in
      bash | sh | zsh | dash | */bash | */sh | */zsh | */dash) return 0 ;;
    esac
  done
  return 1
}

# Split a command line into simple commands. Quoted text stays inside one word,
# and heredoc bodies and comments are dropped, so text that only mentions a PR
# command does not count.
SEGMENTS=()
# For each segment, 1 when a pipe feeds it, or "heredoc" when that pipe may carry
# the text of a heredoc that was not read as a script.
SEGMENT_IS_PIPED=()
# How many heredocs were read as text so far.
HEREDOC_TEXTS=0
# The end of a group, loop or condition, with any redirections. A ( ) ends in a )
# instead, so only its redirections are left.
COMPOUND_END='^[[:space:]]*([}]|done|fi|esac)([[:space:]<>]|$)'
ONLY_OPENS_GROUP='^[[:space:]]*[{][[:space:]]*$'
ONLY_REDIRECTIONS='^[[:space:]]*([0-9]*[<>&].*)?$'
# Before the ( of a <( ) or >( ), which is an argument of the command around it.
OPENS_PROCESS='[<>][[:space:]]*$'
# A heredoc script runs in a child shell, so its cd ends with it.
SCRIPT_START=$'\001start'
SCRIPT_END=$'\001end'
AFTER_HEREDOC=0
AFTER_SUBSTITUTION=0
# Set when a quote, heredoc, or substitution never closed. The parser may then
# have read commands as text.
PARSE_INCOMPLETE=""
# Stands in for a quote while splitting a heredoc with an unquoted delimiter, where
# ' and " are text but the shell still runs $( ) and backticks. The segment that
# holds the text itself starts with this.
HEREDOC_TEXT=$'\001text'
# Stands in for the quote in $'...', where a backslash escapes, unlike in '...'.
ANSI_QUOTE="\$'"
HEREDOC_DELIMITER=""
HEREDOC_IS_QUOTED=""
AFTER_ARITHMETIC=0

# Sets AFTER_HEREDOC to the index just past the line that ends a heredoc.
skip_heredoc() {
  local text="$1" length=${#1} i="$2" delimiter="$3" rest line
  while [ "$i" -lt "$length" ]; do
    rest="${text:i}"
    line="${rest%%$'\n'*}"
    i=$((i + ${#line} + 1))
    if [ "${line#"${line%%[!$'\t']*}"}" = "$delimiter" ]; then
      AFTER_HEREDOC="$i"
      return 0
    fi
  done
  PARSE_INCOMPLETE=1
  AFTER_HEREDOC="$i"
}

# Sets AFTER_SUBSTITUTION to the index of the ) closing a $( that opened before
# index $2. Quotes and heredocs inside it can hold unbalanced text.
find_substitution_end() {
  local text="$1" length=${#1} i="$2" depth=1 quote="" heredocs="" c rest
  while [ "$i" -lt "$length" ]; do
    c="${text:i:1}"
    i=$((i + 1))
    if [ -n "$quote" ]; then
      if [ "$c" = "${quote#\$}" ]; then
        quote=""
      elif [ "$c" = "\\" ] && [ "$quote" != "'" ]; then
        i=$((i + 1))
      fi
      continue
    fi
    if [ "$c" = '$' ] && [ "${text:i:1}" = "'" ]; then
      quote="$ANSI_QUOTE"
      i=$((i + 1))
      continue
    fi
    case "$c" in
      "'" | '"') quote="$c" ;;
      "\\") i=$((i + 1)) ;;
      '(') depth=$((depth + 1)) ;;
      ')')
        depth=$((depth - 1))
        if [ "$depth" -eq 0 ]; then
          AFTER_SUBSTITUTION=$((i - 1))
          return 0
        fi
        ;;
      '<')
        rest="${text:i}"
        if [ "${rest:0:2}" = "<<" ]; then
          i=$((i + 2))
        elif read_heredoc_delimiter "$rest"; then
          heredocs+="$HEREDOC_DELIMITER"$'\n'
          i=$((i + 1))
        fi
        ;;
      $'\n')
        while [ -n "$heredocs" ]; do
          skip_heredoc "$text" "$i" "${heredocs%%$'\n'*}"
          i="$AFTER_HEREDOC"
          heredocs="${heredocs#*$'\n'}"
        done
        ;;
    esac
  done
  PARSE_INCOMPLETE=1
  AFTER_SUBSTITUTION="$length"
}

# Reads the delimiter word from the text after the first < of a heredoc. Fails if
# that text does not start a heredoc.
read_heredoc_delimiter() {
  local text="$1" length=${#1} i=1 quote="" c
  HEREDOC_DELIMITER=""
  HEREDOC_IS_QUOTED=""
  [ "${text:0:1}" = "<" ] || return 1
  [ "${text:1:1}" != "-" ] || i=2
  while [[ "${text:i:1}" == [[:blank:]] ]]; do
    i=$((i + 1))
  done
  while [ "$i" -lt "$length" ]; do
    c="${text:i:1}"
    i=$((i + 1))
    if [ -n "$quote" ]; then
      if [ "$c" = "$quote" ]; then
        quote=""
      else
        HEREDOC_DELIMITER+="$c"
      fi
      continue
    fi
    case "$c" in
      "'" | '"')
        quote="$c"
        HEREDOC_IS_QUOTED=quoted
        ;;
      "\\")
        HEREDOC_DELIMITER+="${text:i:1}"
        HEREDOC_IS_QUOTED=quoted
        i=$((i + 1))
        ;;
      [[:space:]] | ';' | '&' | '|' | '<' | '>' | '(' | ')') break ;;
      *) HEREDOC_DELIMITER+="$c" ;;
    esac
  done
  [ -n "$HEREDOC_DELIMITER" ]
}

# Sets AFTER_ARITHMETIC to the index past a (( )) whose second ( is at index $2.
# In there, << is a shift. Fails for ( (a); b ) without the space, which bash runs
# as nested subshells.
find_arithmetic_end() {
  local text="$1" length=${#1} i="$2" depth=0
  while [ "$i" -lt "$length" ]; do
    case "${text:i:1}" in
      '(') depth=$((depth + 1)) ;;
      ')') depth=$((depth - 1)) ;;
    esac
    i=$((i + 1))
    if [ "$depth" -eq 0 ]; then
      AFTER_ARITHMETIC="$i"
      [ "${text:i:1}" = ")" ]
      return
    fi
  done
  return 1
}

# True when a pipe after segment $1 may carry heredoc text that a group, loop or
# condition prints. $2 says what with such text ended just before it: a "group", or
# an "argument", which leaves the rest of its command in $1.
prints_heredoc() {
  case "$2" in
    argument) return 0 ;;
    group) [[ ! "$1" =~ $ONLY_REDIRECTIONS ]] || return 0 ;;
  esac
  [ "$HEREDOC_TEXTS" -gt 0 ] && [[ "$1" =~ $COMPOUND_END ]]
}

add_segment() {
  SEGMENTS+=("$1")
  SEGMENT_IS_PIPED+=("${2:-}")
}

split_commands() {
  local text="$1" i=0 c quote="${2:-}" segment="" rest length end
  local heredoc_is_script="" arithmetic_end=0 piped=""
  # For each open (, the value of HEREDOC_TEXTS when it opened, innermost first, or 0
  # when its command already carried heredoc text. A < marks a <( ) or >( ). The ) of
  # a case pattern takes one too many, which leaves an older, lower count, or none.
  # Both only make a ( ) count as having heredoc text.
  local opened="" closed_heredoc=""
  # The heredocs opened on this line, one per line: "quoted" or "plain", a space,
  # and the delimiter.
  local heredocs="" heredoc
  length=${#text}
  while [ "$i" -lt "$length" ]; do
    c="${text:i:1}"
    i=$((i + 1))
    if [ "$c" = '$' ] && [ -z "$quote" ] && [ "${text:i:1}" = "'" ]; then
      quote="$ANSI_QUOTE"
      i=$((i + 1))
      continue
    fi
    if [ "$c" = '$' ] && [ "${text:i:1}" = "(" ] && [[ "$quote" != *"'" ]]; then
      find_substitution_end "$text" "$((i + 1))"
      end="$AFTER_SUBSTITUTION"
      split_commands "${text:i+1:end-i-1}"
      segment+="_"
      i=$((end + 1))
      continue
    fi
    if [ "$c" = '`' ] && [[ "$quote" != *"'" ]]; then
      rest="${text:i}"
      rest="${rest%%\`*}"
      split_commands "$rest"
      segment+="_"
      i=$((i + ${#rest} + 1))
      continue
    fi
    if [ -n "$quote" ]; then
      if [ "$c" = "${quote#\$}" ]; then
        quote=""
      elif [ "$c" = "\\" ] && [ "$quote" != "'" ]; then
        case "$quote${text:i:1}" in
          "$ANSI_QUOTE"[nrtvf]) segment+="_" ;;
          *$'\n') ;;
          *) segment+="${text:i:1}" ;;
        esac
        i=$((i + 1))
      else
        case "$c" in
          [[:space:]]) segment+="_" ;;
          *) segment+="$c" ;;
        esac
      fi
      continue
    fi
    case "$c" in
      "'" | '"') quote="$c" ;;
      "\\")
        [ "${text:i:1}" = $'\n' ] || segment+="${text:i:1}"
        i=$((i + 1))
        ;;
      '#')
        if [ -z "$segment" ] || [[ "$segment" =~ [[:space:]]$ ]]; then
          while [ "$i" -lt "$length" ] && [ "${text:i:1}" != $'\n' ]; do
            i=$((i + 1))
          done
        else
          segment+="$c"
        fi
        ;;
      '<')
        rest="${text:i}"
        if [ "${rest:0:2}" = "<<" ]; then
          i=$((i + 2))
        elif [ "$i" -gt "$arithmetic_end" ] && read_heredoc_delimiter "$rest"; then
          heredocs+="${HEREDOC_IS_QUOTED:-plain} $HEREDOC_DELIMITER"$'\n'
          i=$((i + 1))
        fi
        segment+=" < "
        ;;
      '&' | $'\n' | ';' | '|' | '(' | ')')
        if [ "$c" = "&" ] && [[ "$segment" =~ [\<\>]$ || "${text:i:1}" = ">" ]]; then
          segment+="$c"
          continue
        fi
        rest="${text:i:1}"
        if [ "$c$rest" = "((" ] && find_arithmetic_end "$text" "$i"; then
          arithmetic_end="$AFTER_ARITHMETIC"
        fi
        add_segment "$segment" "${piped#\{}"
        if [ "$c" = "(" ]; then
          rest="$HEREDOC_TEXTS"
          # What a pipe carries into a ( ) can come out of it again.
          [ "$piped" != heredoc ] || rest=0
          if [[ "$segment" =~ $OPENS_PROCESS ]]; then
            ! prints_heredoc "$segment" "$closed_heredoc" || rest=0
            rest="<$rest"
          fi
          opened="$rest $opened"
        fi
        # A command can follow its pipe on a later line, in a ( ) or in a { }. || is
        # not a pipe.
        if [ "$c" = "|" ]; then
          if [ "$rest" = "|" ] || [ "${text:i-2:2}" = "||" ]; then
            piped=""
          elif prints_heredoc "$segment" "$closed_heredoc"; then
            piped=heredoc
          elif [ "$piped" != heredoc ]; then
            piped=1
          fi
        elif [[ "$segment" =~ $ONLY_OPENS_GROUP ]]; then
          # Only a heredoc still to come needs this. visual-pr-hook would take the
          # command after a blank line for one that a finished group feeds.
          [ "$piped" != 1 ] || piped="{"
        elif [[ "$segment" == *[![:space:]]* ]]; then
          piped=""
        elif [[ "$c" != [$'\n('] ]] && [ "${text:i-2:2}" != "|&" ]; then
          piped=""
        fi
        closed_heredoc=""
        if [ "$c" = ")" ]; then
          rest="${opened%% *}"
          opened="${opened#* }"
          if [ "${rest#<}" = "" ] || [ "${rest#<}" -lt "$HEREDOC_TEXTS" ]; then
            closed_heredoc=group
            [ "$rest" = "${rest#<}" ] || closed_heredoc=argument
          fi
        fi
        # The shell can be the heredoc's owner or a later command in the pipe.
        if [ -n "$heredocs" ] && is_shell_command "$segment"; then
          heredoc_is_script=1
        fi
        while [ "$c" = $'\n' ] && [ -n "$heredocs" ]; do
          heredoc="${heredocs%%$'\n'*}"
          heredocs="${heredocs#*$'\n'}"
          skip_heredoc "$text" "$i" "${heredoc#* }"
          end="$AFTER_HEREDOC"
          if [ -n "$heredoc_is_script" ]; then
            add_segment "$SCRIPT_START"
            split_commands "${text:i:end-i}"
            add_segment "$SCRIPT_END"
          else
            HEREDOC_TEXTS=$((HEREDOC_TEXTS + 1))
            # The line ended in a pipe, so the command after the body reads it.
            [ -z "$piped" ] || piped=heredoc
          fi
          if [ "${heredoc%% *}" = plain ]; then
            rest="${text:i:end-i}"
            # Splitting is slow, and most heredocs have nothing to split.
            if [[ "$rest" == *"\$("* || "$rest" == *"\`"* ]]; then
              split_commands "$rest" "$HEREDOC_TEXT"
            else
              add_segment "$HEREDOC_TEXT${rest//[[:space:]]/_}"
            fi
          fi
          i="$end"
          [ -n "$heredocs" ] || heredoc_is_script=""
        done
        segment=""
        ;;
      *) segment+="$c" ;;
    esac
  done
  if [ "$quote" = "$HEREDOC_TEXT" ]; then
    segment="$HEREDOC_TEXT$segment"
  elif [ -n "$quote" ]; then
    PARSE_INCOMPLETE=1
  fi
  add_segment "$segment" "$piped"
}

# Last on purpose: callers check it, so a truncated file does not count as
# loaded.
SHELL_COMMAND_PARSER_LOADED=1
