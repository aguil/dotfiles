# Packages and apps moved to dot_config/mise/conf.d/bootstrap-macos.toml.
# mise cannot install editor extensions, so those stay here.
#
# Editor extensions, only when the Cursor IDE is installed. brew runs the
# ~/.local/bin/cursor shim with a stripped PATH, so the shim needs the IDE's CLI
# directory added to find it.
cursor_bin = "/Applications/Cursor.app/Contents/Resources/app/bin"
if File.executable?("#{cursor_bin}/cursor")
  ENV["PATH"] = "#{ENV.fetch("PATH")}:#{cursor_bin}"
  vscode "anysphere.cursorpyright"
  vscode "anysphere.remote-containers"
  vscode "arichika.previewseqdiag-vscode"
  vscode "asvetliakov.vscode-neovim"
  vscode "bierner.markdown-mermaid"
  vscode "dart-code.dart-code"
  vscode "eamodio.gitlens"
  vscode "github.vscode-github-actions"
  vscode "github.vscode-pull-request-github"
  vscode "jetbrains.kotlin"
  vscode "ms-azuretools.vscode-containers"
  vscode "ms-azuretools.vscode-docker"
  vscode "ms-python.debugpy"
  vscode "ms-python.isort"
  vscode "ms-python.python"
  vscode "ms-toolsai.jupyter"
  vscode "ms-toolsai.jupyter-keymap"
  vscode "ms-toolsai.jupyter-renderers"
  vscode "ms-toolsai.vscode-jupyter-cell-tags"
  vscode "ms-toolsai.vscode-jupyter-slideshow"
  vscode "ms-vscode.makefile-tools"
  vscode "ms-vsliveshare.vsliveshare"
  vscode "ms-vsliveshare.vsliveshare-pack"
  vscode "mscgenjs.vscode-mscgen"
  vscode "ryanolsonx.zenburn"
end
