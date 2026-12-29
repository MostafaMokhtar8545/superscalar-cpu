# Source this file in Fish to enable the project-local simulation tools.
set -l hdl_tools_dir (path dirname (status filename))
set -l hdl_tools_bin (path resolve "$hdl_tools_dir/.tools/hdl/bin")
if not contains -- "$hdl_tools_bin" $PATH
    set -gx PATH "$hdl_tools_bin" $PATH
end
