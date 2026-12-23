# `rmvhost.sh`

Undoes [`addvhost.sh`](addvhost.md). It removes a site's Apache vhosts from Homebrew httpd,
takes its `.loc` name out of `/etc/hosts`, deletes its `mkcert` certificate and restarts
httpd. The document root is never touched.

## Usage

```sh
rmvhost.sh [-y] [--keep-certs] <domain>
```

| Argument       | Meaning |
| -------------- | ------- |
| `-y`, `--yes`  | Skip the confirmation prompt. |
| `--keep-certs` | Leave `~/devcerts/<domain>.loc.pem` and `<domain>.loc-key.pem` in place. |
| `<domain>`     | Site name, with or without the `.loc` suffix. |

```sh
rmvhost.sh mysite                # lists what it will remove, then asks
rmvhost.sh -y mysite.loc
rmvhost.sh --keep-certs mysite
```

## What it removes

- Every `<VirtualHost>` block in `/opt/homebrew/etc/httpd/extra/httpd-vhosts.conf` whose
  `ServerName` is `<domain>.loc`, on any port.
- `<domain>.loc` from `/etc/hosts`. If the line lists other names too (for example
  `127.0.0.1 localhost a.loc b.loc`), only that name is removed. A line left with no names
  is deleted.
- `~/devcerts/<domain>.loc.pem` and `~/devcerts/<domain>.loc-key.pem`, unless you pass
  `--keep-certs`.

Running it on a site that is already gone does nothing. Running it on a partly set up site
removes whatever pieces are there.

Before touching `/etc/hosts` the script runs `apachectl configtest`. If that fails it
restores the backup it took at `httpd-vhosts.conf.bak` and stops. It also refuses to write
a hosts file that no longer has a `localhost` entry.

Run it **without** `sudo`, the same as `addvhost.sh`. It uses sudo only for the
`/etc/hosts` rewrite.
