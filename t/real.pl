# Makes random configurations, starts a real nginx with them, and compares what it does with what whichblock says.
#   perl t/real.pl NGINX SEED
use strict;
use warnings;
use Cwd 'getcwd';
use File::Temp 'tempdir';
use IO::Socket::INET;

require './whichblock';

my ($nginx, $seed) = (@ARGV, 1);
srand $seed;
my $dir = tempdir(CLEANUP => 1);
chmod 0755, $dir;
my ($port, $names_port, $back) = map { 18000 + 3 * $seed + $_ } 0 .. 2;
my (@lines, @servers);

sub pick { return $_[ rand @_ ] }
sub say_line { push @lines, $_[0]; return scalar @lines }
sub path { my $p = ''; $p .= '/' . pick(qw(a b ab a-b a.php B img c.png)) for 1 .. 1 + rand 3; return $p . pick('', '', '/') }

my @patterns = ('\.php$', '^/a', '^/(a|b)/(.*)$', '\.(png|php)$', 'b/', '^/ab?/', '/[a-z]+$', 'B', '^/img/(?<name>.+)$', '/$');
sub rewrite_rule {
    return pick('rewrite ^/a/(.*)$ /b/$1', 'rewrite ^/(.*)/ab$ /$1/', 'rewrite b /img/x', 'rewrite ^/B(.*)$ /ab$1?z=1', 'rewrite ^/a-b/(.*)$ /a/$1?', 'rewrite \.php$ /a.php/$args') . pick('', ' last', ' break', ' last', ' redirect', ' permanent') . ';';
}

# What a location does. The headers tell which one it was.
sub body {
    my ($kind, $name, $depth, $server) = @_;
    my $line = @lines;
    say_line(qq(add_header X-Block "$line" always; add_header X-File \$request_filename always;));
    say_line(rewrite_rule()) if rand() < 0.15;
    say_line('if ($request_uri ~ ' . pick('b', 'q=1', '^/a') . ') { ' . pick('return 402;', 'set $x if;', rewrite_rule()) . ' }') if rand() < 0.1;
    my $do = rand;
    my $regex = $kind =~ /^~/ || $name =~ /^\@/;
    if ($do < 0.35) { say_line("proxy_pass http://127.0.0.1:$back" . ($regex ? '' : pick('', '/', '/x', '/x/', '/a/')) . ';') }
    elsif ($do < 0.4) { say_line("proxy_pass http://127.0.0.1:$back" . pick('$uri', '$request_uri', '/v$uri?$args', '') . '$no;') }
    elsif ($do < 0.5) { say_line('return ' . pick('200 "$uri|$args|$1"', '204', '302 /x$request_uri', '301 https://$host$uri$is_args$args') . ';') }
    elsif ($do < 0.6 && !$regex && $name !~ /^\@/) { say_line("alias $dir/alias" . pick('', '/') . ';') }
    elsif ($do < 0.7) { say_line("root $dir/other;") }
    elsif ($do < 0.85) { say_line('try_files $uri ' . pick('$uri/ ', '') . pick('/a/b', '/img/x?q=$uri', '@back', '=404', '/a.php?$args') . ';') }
    if ($depth < 2 && $kind ne '=' && $name !~ /^\@/ && rand() < 0.3) { blocks($depth + 1, $regex ? undef : $name, 1 + rand 3) }
}

sub blocks {
    my ($depth, $inside, $count) = @_;
    my %seen;
    for (1 .. $count) {
        my $kind = $depth && !defined $inside ? pick('~', '~*') : pick('', '', '', '=', '^~', '~', '~*', '~');
        my $name = $kind =~ /^~/ ? pick(@patterns) : defined $inside ? $inside . pick('', 'a', '/b', 'ab/', 'c.png') : rand() < 0.2 ? '/' : path();
        next if $kind !~ /^~/ && $seen{ ($kind eq '=' ? '=' : '') . $name }++;
        next if $kind !~ /^~/ && $name eq ($inside // '-') && $depth;
        say_line("location $kind $name {");
        body($kind, $name, $depth);
        say_line('}');
    }
}

say_line($_) for 'daemon on; worker_processes 1;', "pid $dir/pid; error_log $dir/error.log crit;", 'events { worker_connections 200; }', 'http {', 'access_log off; absolute_redirect off; keepalive_requests 1000000; server_names_hash_bucket_size 128;', "root $dir/root;", (map { "$_ $dir/tmp;" } qw(client_body_temp_path proxy_temp_path fastcgi_temp_path uwsgi_temp_path scgi_temp_path)), 'map $host $no { default ""; }';
say_line("server { listen 127.0.0.1:$back; location / { return 200 \"\$request_uri\"; } }");
for my $n (1 .. 150) {
    my $line = say_line('server {');
    say_line(qq(listen 127.0.0.1:$port; server_name s$n.test; add_header X-Block "server" always; add_header X-File \$request_filename always; merge_slashes ) . pick('on', 'on', 'off') . ';');
    say_line(rewrite_rule()) if rand() < 0.1;
    say_line('index ' . pick('x.html', 'a.php') . ';') if rand() < 0.2;
    blocks(0, undef, 1 + rand 9);
    say_line('location @back {'); body('', '@back', 2); say_line('}');
    say_line('}');
}
my (%taken, @hosts);
@hosts = map { join('.', map { pick(qw(a b www com)) } 1 .. 1 + rand 4) } 1 .. 300;
for my $n (1 .. 60) {
    my $base = join '.', map { pick(qw(a b www com)) } 1 .. 1 + rand 3;
    my $name = pick($base, "*.$base", ".$base", "$base.*", '~^' . pick('a', 'www', '(b|com)\.') , '~' . pick('com$', 'b\.a', '^\w+$'));
    my $line = @lines + 1;
    next if $taken{$name}++ || ($name =~ /^\.(.*)/ && ($taken{$1}++ | $taken{"*.$1"}++)) || $taken{".$name"} || ($name =~ /^\*(.*)/ && $taken{$1});
    say_line("server { listen 127.0.0.1:$names_port; server_name $name; location / { return 200 $line; } }");
}

open my $out, '>', "$dir/nginx.conf" or die $!;
print $out map { "$_\n" } @lines, '}';
close $out;
mkdir "$dir/$_" for qw(root other alias tmp);
system($nginx, '-q', '-p', $dir, '-c', "$dir/nginx.conf") == 0 or do { system 'cat', "$dir/nginx.conf" if $ENV{SHOW}; die "nginx does not start\n" };
END { local $?; if ($dir && open my $in, '<', "$dir/pid") { chomp(my $pid = <$in> // ''); kill 'QUIT', $pid if $pid } }

my %open;
sub get {
    my ($to, $host, $uri) = @_;
    for my $try (1 .. 2) {
        my $s = $open{$to} //= IO::Socket::INET->new(PeerAddr => "127.0.0.1:$to", Timeout => 5) // die "no connection: $!\n";
        print $s "GET $uri HTTP/1.1\r\nHost: $host\r\n\r\n";
        my $first = <$s>;
        if (!defined $first) { delete $open{$to}; next }
        my %h = (code => $first =~ /^\S+ (\d+)/);
        while (defined(my $line = <$s>)) { $line =~ s/\r?\n$//; last if $line eq ''; $h{ lc $1 } = $2 if $line =~ /^(.*?): (.*)/ }
        my $body = '';
        if (($h{'transfer-encoding'} // '') eq 'chunked') { while (my $size = hex(<$s> =~ s/\s//gr)) { my $part = ''; read $s, $part, $size; $body .= $part; <$s> } <$s> }
        else { read $s, $body, $h{'content-length'} // 0 if $h{code} != 204 }
        delete $open{$to} if ($h{connection} // '') eq 'close';
        return { %h, body => $body };
    }
    die "nginx hangs up on $uri\n";
}

my $config = WhichBlock::load(WhichBlock::slurp("$dir/nginx.conf"), "$dir/nginx.conf");
my ($asked, $wrong, %kinds) = (0, 0);
sub compare {
    my ($what, $real, $said) = @_;
    $asked++;
    return if $real eq $said;
    return if ++$wrong > 6;
    print "RESULT $what\n  nginx      $real\n  whichblock $said\n";
    return if $wrong > 2 || $what !~ /line (\d+)/;
    my $i = $1;
    do { print "  line $i: $lines[$i - 1]\n" } until $lines[$i++] =~ /^server/;
}

for my $n (1 .. 150) {
    for (1 .. 40) {
        my $uri = path();
        $uri =~ s/a/%61/ if rand() < 0.1;
        $uri =~ s{/}{//} if rand() < 0.1;
        $uri .= pick('/..', '/../a', '/.', '/./b', '%2Fb', '%20b', '%25', '%3Fb') if rand() < 0.2;
        $uri .= '?' . pick('q=1', 'q=1&r=%20', '') if rand() < 0.3;
        my $real = get($port, "s$n.test", $uri);
        my $r = eval { $config->ask(url => "http://s$n.test:$port$uri", ip => '127.0.0.1', files => 1) };
        if (!$r) { compare("$uri", $real->{code}, $@ =~ /answers (\d+)/ ? $1 : $@); next }
        my $x = $r->{result};
        my $where = $r->{location} ? $r->{location}{node}{line} : 'server';
        $kinds{ $x->{type} }++;
        # proxy_pass with $uri sends a blank or a % as it is, and then the server behind it says 400
        next if $x->{type} eq 'proxy' && $x->{to} =~ / |%(?![0-9A-F]{2})/;
        my ($is, $says) = ($real->{'x-block'} // '-', $where);
        # An error of nginx itself has the headers of the place where it went wrong
        if ($x->{type} eq 'return' && $x->{code} == 500) { ($is, $says) = ($real->{code}, 500) }
        elsif ($x->{type} eq 'proxy') { $is .= " $real->{code} $real->{body}"; $says .= " 200 " . ($x->{to} =~ s{^http://127\.0\.0\.1:\d+}{}r) }
        elsif ($x->{type} eq 'redirect') { $is .= " $real->{code} " . ($real->{location} // '-'); $says .= " $x->{code} $x->{to}" }
        elsif ($x->{type} eq 'file') { $is .= ' ' . ($real->{'x-file'} // '-'); $says .= " $x->{to}" }
        else { $is .= " $real->{code}"; $says .= " $x->{code}"; if ($x->{code} == 200) { $is .= " $real->{body}"; $says .= " $x->{to}" } }
        compare("server on line $r->{server}{line}, $uri", $is, $says);
    }
}
for my $host (@hosts) {
    my $r = $config->ask(url => "http://$host:$names_port/", ip => '127.0.0.1');
    compare("host $host", get($names_port, $host, '/')->{body}, $r->{server}{line});
}
print "RESULT seed $seed: $asked requests, $wrong different (" . join(', ', map { "$kinds{$_} $_" } sort keys %kinds) . ")\n";
if ($wrong && $ENV{SHOW}) { my $i; print map { ++$i . ": $_\n" } @lines }
exit($wrong ? 1 : 0);
