> **Note:** This project is no longer actively developed. The code and releases stay available.

# whichblock

[![CI](https://github.com/z00mggwp/whichblock/actions/workflows/ci.yml/badge.svg)](https://github.com/z00mggwp/whichblock/actions/workflows/ci.yml)

The picture is in the folder, the path is right, and nginx still says 404. Which `location` is answering?

whichblock reads your nginx configuration and tells **which `server` and `location` block answers a URL, why, and where the request ends up**:

```
$ sudo whichblock https://example.com/uploads/cat.jpg

server    example.com                             /etc/nginx/sites-enabled/shop:7
          its server_name is example.com

location  ~* \.(jpg|png|css|js)$                  /etc/nginx/sites-enabled/shop:24
          it is the first pattern that matches, and patterns go before prefixes
          not /                                   only a prefix                 /etc/nginx/sites-enabled/shop:12
          not /uploads/                           only a prefix                 /etc/nginx/sites-enabled/shop:20

file      /var/www/shop/uploads/cat.jpg           /etc/nginx/sites-enabled/shop:24
          this file does not exist, so the answer is 404
```

There it is: the pattern for the cache headers took the request away from `location /uploads/` and its `alias`. With `location ^~ /uploads/` it works.

## Install

It is one Perl script. Perl is already there on nearly every Linux server, and nothing else is needed.

```
sudo curl -fsSLo /usr/local/bin/whichblock https://github.com/z00mggwp/whichblock/releases/latest/download/whichblock
sudo chmod +x /usr/local/bin/whichblock
```

## Use

```
sudo whichblock https://example.com/api/users        ask the nginx on this server
whichblock -c nginx.conf http://localhost/api/       read a file, for example before a deploy
ssh server sudo nginx -T | whichblock - https://example.com/
docker exec web nginx -T | whichblock - http://localhost/
```

| Option | |
| --- | --- |
| `-X POST` | Another method than GET |
| `-H 'Name: value'` | A header, for `if` and `map` |
| `--ip ADDRESS` | The address that the request comes in on, when servers listen on different ones |
| `--files`, `--no-files` | Look which files exist, for `try_files` and `index`. On by itself when it asks the nginx on this server |
| `--short` | One line for scripts: server, location, answer |

It sends no request and changes nothing. Root is only needed because `nginx -T` reads the certificates.

## What it follows

- `listen`, default servers, and `server_name` with stars and patterns
- `location` with `=`, `^~`, `~`, `~*`, inside of each other and with a name (`@app`)
- `proxy_pass` with and without a path, so you see what the slash at the end does:

```
location  /api                                    app.conf:8
          it is the longest prefix

goes to   http://127.0.0.1:3000//users            app.conf:9
          proxy_pass has a path: / takes the place of /api

note      The path of proxy_pass and the one of the location do not both end with /. That is why the address looks like this.
```

- `rewrite`, `return`, `if`, `set`, `map`, `internal`
- `root`, `alias`, `index`, `try_files`, and the script that `fastcgi_pass` runs
- The slash that nginx adds by itself, decoded `%2F`, `//` and `/../`

## Does it do the same as nginx?

That is tested, not only hoped. The test makes random configurations with nested locations, patterns, rewrites and `try_files`, starts a real nginx with them, sends requests, and compares the block, the address and the file. Each change runs through more than 60,000 requests on each of nginx 1.18, 1.24 and the newest one.

## What it does not know

- Variables of other modules, such as `$geoip_country_code`, and `$remote_addr`. They stay in the answer as a name, and an `if` about them counts as not true. It says so.
- `error_page`, logins, limits and Lua code. They can still change the answer.
- Whether the program behind `proxy_pass` is running.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). A configuration where nginx and whichblock differ is the best thing you can send. [MIT](LICENSE)
