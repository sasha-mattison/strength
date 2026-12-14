# Source before building: `source env.fish`
fish_add_path --path --move $HOME/.local/share/swiftly/bin $HOME/xtool/.build/out/Products/Debug-linux-x86_64
set -gx XTOOL_BUILD_SYSTEM native
