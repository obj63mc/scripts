# `tailscale-cleanup.sh`

Run after `brew upgrade tailscale`. It restarts the Tailscale daemon so it runs the new
version, brings Tailscale back up with SSH enabled, and deletes the old version from the
Homebrew Cellar.

Steps, in order:

1. `tailscale down`
2. `sudo brew services stop tailscale`
3. `sudo brew services start tailscale`
4. `tailscale up --ssh`
5. `sudo rm -rf` every directory in `/opt/homebrew/Cellar/tailscale/` except the version
   Homebrew links at `/opt/homebrew/opt/tailscale`.

## Usage

```sh
brew upgrade tailscale
tailscale-cleanup.sh        # prompts for your sudo password
```

## Dependencies

```sh
brew install tailscale
```
