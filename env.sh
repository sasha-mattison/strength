# Source before building: `source env.sh` (bash/zsh)
export PATH="$HOME/.local/share/swiftly/bin:$HOME/xtool/.build/out/Products/Debug-linux-x86_64:$PATH"
# swift-build fails probing the linker on Linux; use the native build system (patched xtool).
export XTOOL_BUILD_SYSTEM=native
