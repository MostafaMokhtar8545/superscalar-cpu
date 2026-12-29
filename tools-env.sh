# Source this file in Bash to enable the project-local simulation tools.
hdl_tools_bin=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.tools/hdl/bin" && pwd)
case ":$PATH:" in
    *":$hdl_tools_bin:"*) ;;
    *) export PATH="$hdl_tools_bin:$PATH" ;;
esac
unset hdl_tools_bin
