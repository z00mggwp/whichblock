use strict;
use warnings;
use Test::More;
use File::Temp 'tempdir';

require './whichblock';

sub config { return WhichBlock::load($_[0], $_[1] // '-') }
sub answer { my ($text, $url, %more) = @_; my $r = config($text)->ask(url => $url, %more); return join ' ', WhichBlock::result($r) }
sub block { my ($text, $url, %more) = @_; my $r = config($text)->ask(url => $url, %more); return $r->{location} ? $r->{location}{show} : '(none)' }
sub server { my ($text, $url, %more) = @_; my $r = config($text)->ask(url => $url, %more); return $r->{server}{line} }
sub fails { my ($text, $url, $with, $what) = @_; eval { config($text)->ask(url => $url) }; like $@, $with, $what }

my $order = 'server {
 location / { }
 location = /a { }
 location /a { }
 location /a/b/ { }
 location ^~ /static/ { location ~ \.gz$ { } }
 location ~ \.php$ { }
 location ~* \.(gif|php)$ { }
}';
is block($order, '/x'), '/', 'the shortest prefix';
is block($order, '/a'), '= /a', 'exact goes first';
is block($order, '/ab'), '/a', 'a prefix is not a folder';
is block($order, '/a/b/c'), '/a/b/', 'the longest prefix';
is block($order, '/a/b/c.php'), '~ \.php$', 'a pattern goes before a prefix';
is block($order, '/a/c.GIF'), '~* \.(gif|php)$', 'any case';
is block($order, '/static/x.php'), '^~ /static/', '^~ stops the search';
is block($order, '/static/x.gz'), '~ \.gz$', 'a pattern inside of ^~';
is block($order, '/%61'), '= /a', 'decoded before the search';
is block($order, '/x/../a'), '= /a', 'dots are gone before the search';
is block($order, '//a'), '= /a', 'two slashes are one';
is block('server { location ~\.php$ { } location =/b { } }', '/x.php'), '~ \.php$', 'no blank after the sign';
is block('server { location /a { } }', '/b'), '(none)', 'no location';

my $names = 'server { listen 80; server_name a.com; }
server { listen 80; server_name *.a.com; }
server { listen 80; server_name www.*; }
server { listen 80; server_name ~^(?<user>\w+)\.b\.com$; root /home/$user; }
server { listen 80 default_server; server_name _; }
server { listen 80; server_name *.x.a.com .c.com; }
server { listen 81; server_name a.com; }
server { listen 10.0.0.1:80; server_name a.com; }';
is server($names, 'http://a.com/'), 1, 'the exact name';
is server($names, 'http://A.com./'), 1, 'capital letters and a dot at the end';
is server($names, 'http://y.a.com/'), 2, 'a star in front';
is server($names, 'http://y.x.a.com/'), 6, 'the longest star';
is server($names, 'http://www.a.com/'), 2, 'a star in front goes before one behind';
is server($names, 'http://www.org/'), 3, 'a star behind';
is server($names, 'http://c.com/'), 6, 'a dot covers the name itself';
is server($names, 'http://n.c.com/'), 6, 'and what is in front of it';
is server($names, 'http://joe.b.com/'), 4, 'a pattern';
is answer($names, 'http://joe.b.com/x'), 'file /home/joe/x', 'the pattern gives a variable';
is server($names, 'http://nobody/'), 5, 'the default server';
is server($names, 'http://nobody:81/'), 7, 'the first is the default';
is server($names, 'http://a.com/', ip => '10.0.0.1'), 8, 'an address of its own';
is server($names, '/', headers => { Host => 'y.a.com' }), 2, 'the host header';
fails $names, 'https://a.com/', qr/port 443. There is: 80, 81/, 'nobody listens';

my $proxy = 'http { upstream app { server 10.0.0.2:3000; } server {
 location /one/ { proxy_pass http://app; }
 location /two/ { proxy_pass http://app/; }
 location /three { proxy_pass http://app/; }
 location /four/ { proxy_pass http://app/v1/; }
 location /five/ { rewrite ^/five/(.*)$ /$1 break; proxy_pass http://app; }
 location /six/ { proxy_pass http://app$request_uri; }
} }';
is answer($proxy, '/one/a%20b?x=1'), 'goes to http://app/one/a%20b?x=1', 'without a path';
is answer($proxy, '/two/a%20b?x=1'), 'goes to http://app/a%20b?x=1', 'a path that is only /';
is answer($proxy, '/three/a'), 'goes to http://app//a', 'the famous two slashes';
is answer($proxy, '/four/a'), 'goes to http://app/v1/a', 'another path';
is answer($proxy, '/five/a?x=1'), 'goes to http://app/a?x=1', 'a rewrite';
is answer($proxy, '/six/a%2Fb'), 'goes to http://app/six/a%2Fb', 'variables';
is answer($proxy, '/two?x=1'), '301 to /two/?x=1', 'the missing slash';
like WhichBlock::report(config($proxy)->ask(url => '/two/a')), qr/app is 10\.0\.0\.2:3000/, 'names the upstream';

my $rules = 'http { map $http_x_beta $app { default old; "yes" new; ~^v\d v; } server {
 root /srv;
 if ($request_method = POST) { return 405; }
 if ($http_user_agent ~* "(bot|spider)") { return 403 "no $1"; }
 rewrite ^/old/(.*)$ /new/$1 permanent;
 rewrite ^/short$ /a?b=1 last;
 location /a { return 200 "$uri $args"; }
 location /app/ { proxy_pass http://$app; }
 location /pics/ { alias /data/; }
 location ~ ^/u/(\w+)/(.+)$ { alias /home/$1/www/$2; }
 location /in/ { internal; }
 location /shut/ { deny all; }
 location ~ ^/lost/(.*)$ { rewrite ^/no/(.*)$ /x; return 200 "[$1]"; }
 location /round { rewrite ^ /round last; }
 location /site/ { try_files $uri /front.php?q=$uri; }
 location /name/ { try_files $uri @app; }
 location /none/ { try_files $uri =404; }
 location @app { proxy_pass http://app; }
 location = /front.php { fastcgi_pass php; fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name; }
} }';
is answer($rules, '/', method => 'POST'), '405 method not allowed', 'if with a method';
is answer($rules, '/', headers => { 'User-Agent' => 'GoogleBot' }), '403 no Bot', 'if with a header';
is answer($rules, '/old/x?y=1'), '301 to /new/x?y=1', 'a rewrite that sends away';
is answer($rules, '/short?c=2'), '200 /a b=1&c=2', 'a rewrite with arguments';
is answer($rules, '/app/'), 'goes to http://old/app/', 'the default of a map';
is answer($rules, '/app/', headers => { 'X-Beta' => 'YES' }), 'goes to http://new/app/', 'a word in a map';
is answer($rules, '/app/', headers => { 'X-Beta' => 'v2' }), 'goes to http://v/app/', 'a pattern in a map';
is answer($rules, '/pics/a.png'), 'file /data/a.png', 'alias';
is answer($rules, '/u/joe/a/b'), 'file /home/joe/www/a/b', 'alias with a pattern';
is answer($rules, '/in/x'), '404 not found', 'internal';
is answer($rules, '/shut/x'), '403 forbidden', 'deny all';
is answer('server { rewrite ^/old$ /new; location / { root /srv; } location /a { try_files $uri /old; } }', '/a'), 'file /srv/new', 'the rules of the server run again after try_files';
is answer($rules, '/lost/x'), '200 []', 'a rewrite that does not match empties $1';
is answer($rules, '/round'), '500 error of the server', 'around in a circle';
is answer($rules, '/site/x'), 'goes to php', 'try_files goes on';
is answer($rules, '/name/x?a=1'), 'goes to http://app/name/x?a=1', 'a location with a name';
is answer($rules, '/none/x'), '404 not found', 'try_files ends';
is answer($rules, '/x'), 'file /srv/x', 'root';
like WhichBlock::report(config($rules)->ask(url => '/site/x')), qr{it runs /srv/front\.php}, 'names the script';

fails 'server { listen 80 }', '/', qr/^-:1: /, 'a missing ;';
fails "server {\n listen 80;\n", '/', qr/missing at the end/, 'a missing }';
fails 'server { location ~ "(" { } }', '/', qr/pattern cannot be read/, 'a broken pattern';
fails 'server { location ~ "(?{ die 7 })" { } }', '/', qr/pattern cannot be read/, 'code in a pattern is not run';
fails 'events { }', '/', qr/no server block/, 'no server';
fails 'server { }', '/../x', qr/400/, 'out of the site';
is block("server {\n# location / { }\n location /a#b { }\n content_by_lua_block { if x then y = '}' end -- }\n }\n location \"/c d\" { } }", '/c%20d'), '/c d', 'comments, Lua and quotes';

my $all = "nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
# configuration file /etc/nginx/nginx.conf:
http {
  include mime.types;
  include /etc/nginx/sites/*.conf;
}
# configuration file /etc/nginx/mime.types:
types { }
# configuration file /etc/nginx/sites/b.conf:
server { include snip; }
# configuration file /etc/nginx/snip:

location /b { return 204; }
";
my $r = config($all, 'nginx.conf')->ask(url => '/b');
is "$r->{location}{node}{file}:$r->{location}{node}{line}", '/etc/nginx/snip:2', 'the output of nginx -T';

my $dir = tempdir(CLEANUP => 1);
mkdir "$dir/conf.d";
for (['nginx.conf', 'http { include conf.d/*.conf; include gone.conf; }'], ['conf.d/a.conf', "server {\n root $dir;\n location / { try_files \$uri \$uri/ /index.html; }\n location /img/ { } }"], ['index.html', 'x']) { open my $out, '>', "$dir/$_->[0]" or die $!; print $out $_->[1]; close $out }
my $disk = WhichBlock::load(WhichBlock::slurp("$dir/nginx.conf"), "$dir/nginx.conf");
is scalar(@{ $disk->{missing} }), 1, 'says which file is missing';
is join(' ', WhichBlock::result($disk->ask(url => '/shop', files => 1))), "file $dir/index.html", 'looks for the files';
is join(' ', WhichBlock::result($disk->ask(url => '/', files => 1))), "file $dir/index.html", 'finds the index';
is answer('server { location / { rewrite ^/a(.*)$ /b$1; root /srv; } }', '/a%3Fb'), 'file /srv/b?b', 'a ? from the address starts no arguments';

done_testing;
