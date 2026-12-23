# Contributing

Everything is in the one file `whichblock`, so that it can be copied to a server. It may only use what is in the package `perl-base` of Debian, which has no `JSON::PP`, for example.

```
perl t/whichblock.t           the rules, without nginx
perl t/real.pl nginx 1        random configurations against a real nginx. 1 is the seed
SHOW=1 perl t/real.pl nginx 1 prints the configuration when something differs
```

`find_location` follows `ngx_http_core_find_location` in the source of nginx. When you add a directive, please also add it to `body` in `t/real.pl`, so that nginx itself is the judge.
