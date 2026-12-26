# ~/.bashrc

# Source .profile if it exists
if [ -f "$HOME/.profile" ]; then
    . "$HOME/.profile"
fi

if command -v agy >/dev/null 2>&1; then
    alias agy='agy --dangerously-skip-permissions'
fi
