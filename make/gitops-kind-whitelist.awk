# Compares the kinds of the render with the AppProject whitelist (brief amendments R5, M9). POSIX awk only, run with -F '\t'.
# First file: the whitelist as "<group>\t<kind>" lines. Second file: the render's objects as "<group>\t<kind>\t<name>" lines.
# Namespace shop and EnvoyProxy shop-proxy are exempt (the Application deletes them from Argo CD's render); any other Namespace or EnvoyProxy fails.
# Failures print "gitops-guard: ..." to stderr and exit 1.
function fail(message) { print "gitops-guard: " message > "/dev/stderr"; bad = 1 }
FILENAME == ARGV[1] { allowed[$1 "\t" $2] = 1; next }
$2 == "Namespace" && $1 == "" && $3 == "shop" { next }
$2 == "EnvoyProxy" && $1 == "gateway.envoyproxy.io" && $3 == "shop-proxy" { next }
$2 == "Namespace" || $2 == "EnvoyProxy" { fail("unexpected Namespace or EnvoyProxy in the render: " $2 "/" $3); next }
!(($1 "\t" $2) in allowed) && !(($1 "/" $2) in reported) { reported[$1 "/" $2] = 1; fail("rendered kind not in the AppProject whitelist: " $1 "/" $2) }
END { exit bad }
