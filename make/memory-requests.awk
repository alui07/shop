# Sums memory requests, one per input line (an empty line is a container without a request). Run as: awk -v ns=<ns> -v limit=<MiB> -f make/memory-requests.awk
{
	value = $0
	unit = value
	sub(/^[0-9.]+/, "", unit)
	sub(/[A-Za-z]+$/, "", value)
	mib = (unit == "Gi") ? value * 1024 : (unit == "Mi") ? value : (unit == "Ki") ? value / 1024 : (unit == "G") ? value * 953.67 : (unit == "M") ? value * 0.95367 : (unit == "") ? value / 1048576 : -1
	if ($0 == "" || mib < 0) { bad++; next }
	total += mib
}
END {
	printf "%s memory requests: %.0f MiB (limit %d MiB)\n", ns, total, limit
	if (bad) { print "a container in " ns " has no memory request or an unknown unit" > "/dev/stderr"; exit 1 }
	if (total > limit) { print ns " memory requests exceed the limit" > "/dev/stderr"; exit 1 }
}
