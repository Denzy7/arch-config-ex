#!/usr/bin/env bash
# dig-all.sh — query every common DNS record type for a domain against
# each authoritative nameserver AND a set of public resolvers, then
# flag any record types where the servers disagree.
#
# DNS has no "list all names" query, so names below the domain are found by:
#   1. Zone transfer (AXFR), if any nameserver allows it
#   2. Certificate Transparency logs (crt.sh) — real subdomains that have had
#      TLS certificates issued
#   3. A built-in list of well-known names (_dmarc, DKIM selectors, MTA-STS,
#      SRV records, and hosts commonly set up as CNAMEs)
#   4. Names you pass on the command line or in a wordlist file
#
# Usage:
#   ./dig-all.sh example.com
#   ./dig-all.sh example.com api shop vpn            # extra subdomains
#   ./dig-all.sh example.com myselector._domainkey   # a DKIM selector not in the list
#   NS_EXTRA="ns1.oldhost.com ns2.oldhost.com" ./dig-all.sh example.com
#        ^ add nameservers that are NOT currently delegated (e.g. old provider)
#   WORDLIST=subs.txt ./dig-all.sh example.com       # one subdomain per line
#   NO_CRTSH=1 ./dig-all.sh example.com              # skip the crt.sh lookup
#   MAX_CT=500 ./dig-all.sh example.com              # names taken from crt.sh (default 200)
#
# Requires: dig (bind-utils / dnsutils); curl for the crt.sh lookup

set -u

DOMAIN="${1:?Usage: $0 domain [subdomain ...]}"
DOMAIN="${DOMAIN%.}"; DOMAIN=$(echo "$DOMAIN" | tr 'A-Z' 'a-z')
shift
USER_SUBS=("$@")
MAX_CT="${MAX_CT:-200}"

TYPES=(A AAAA CNAME MX NS SOA TXT CAA SRV PTR NAPTR DS DNSKEY HTTPS SVCB TLSA)
PUBLIC_RESOLVERS=(1.1.1.1 8.8.8.8 9.9.9.9 208.67.222.222)

# Common DKIM selectors (Google, Microsoft 365, Mailchimp, SendGrid, Amazon SES,
# Zoho, Proton, Mailgun, ...) — checked as <selector>._domainkey.<domain>
DKIM_SELECTORS=(google selector1 selector2 default dkim mail k1 k2 k3 s1 s2 smtp
  mandrill mxvault pm protonmail protonmail2 protonmail3 zoho zmail
  sig1 everlytickey1 everlytickey2 cm mailjet mailgun mta)

# Other well-known names, checked as <name>.<domain>
DEFAULT_SUBS=(
  # Email authentication / policy
  _dmarc _mta-sts mta-sts _smtp._tls default._bimi
  # Mail hosts
  mail webmail smtp imap pop mx autodiscover autoconfig
  # Microsoft 365 / Teams (usually CNAMEs)
  lyncdiscover sip enterpriseregistration enterpriseenrollment msoid
  # Hosts commonly pointed at third-party services via CNAME
  www ftp shop store blog news help support docs status app api portal
  login sso auth admin dashboard cdn static assets img images media files
  link links click track email go info events careers jobs community forum
  wiki dev staging test beta demo m mobile web secure vpn remote
  calendar drive meet chat crm marketing em url ww w3
  # Domain verification / certificate validation
  _acme-challenge _domainconnect
  # Common SRV records
  _autodiscover._tcp _imaps._tcp _imap._tcp _submission._tcp _submissions._tcp
  _pop3s._tcp _sip._tls _sip._tcp _sipfederationtls._tcp _xmpp-server._tcp
  _xmpp-client._tcp _caldavs._tcp _carddavs._tcp
)

# --- Collect nameservers ---------------------------------------------------
PARENT_NS=$(dig +short NS "$DOMAIN" | sed 's/\.$//' | sort -u)
TLD="${DOMAIN##*.}"
TLD_NS=$(dig +short NS "$TLD." | head -n1)
DELEGATED_NS=$(dig +norec +noall +authority NS "$DOMAIN" @"$TLD_NS" 2>/dev/null \
               | awk '$4=="NS"{print $5}' | sed 's/\.$//' | sort -u)

ALL_NS=$(printf "%s\n%s\n%s\n" "$PARENT_NS" "$DELEGATED_NS" "${NS_EXTRA:-}" \
         | tr ' ' '\n' | grep -v '^$' | sort -u)

echo "=== Nameservers for $DOMAIN ==="
echo "From resolver (zone NS):  $(echo $PARENT_NS)"
echo "From TLD ($TLD_NS):       $(echo $DELEGATED_NS)"
[ -n "${NS_EXTRA:-}" ] && echo "Extra (manual):           $NS_EXTRA"
if [ "$PARENT_NS" != "$DELEGATED_NS" ]; then
  echo "!! Zone NS and TLD delegation differ — check registrar settings."
fi
echo

SERVERS=($ALL_NS "${PUBLIC_RESOLVERS[@]}")
FIRST_NS=$(echo "$ALL_NS" | head -n1)
[ -z "$FIRST_NS" ] && FIRST_NS=1.1.1.1

DOMAIN_RE="${DOMAIN//./\\.}"
AXFR_NAMES=""

# --- Zone transfer attempt (usually refused, but complete if allowed) ------
echo "=== AXFR attempts ==="
for ns in $ALL_NS; do
  out=$(dig +noall +answer AXFR "$DOMAIN" @"$ns" 2>/dev/null)
  if [ -n "$out" ]; then
    echo "-- $ns ALLOWED zone transfer (full zone below):"
    echo "$out"
    AXFR_NAMES+=$'\n'$(echo "$out" | awk '{print $1}' | sed 's/\.$//')
  else
    echo "-- $ns refused (normal)"
  fi
done
echo

# --- Certificate Transparency lookup ---------------------------------------
CT_NAMES=""
if [ -z "${NO_CRTSH:-}" ] && command -v curl >/dev/null 2>&1; then
  echo "=== Certificate Transparency (crt.sh) ==="
  CT_NAMES=$(curl -s --max-time 60 "https://crt.sh/?q=%25.${DOMAIN}&output=json" \
    | grep -o '"name_value":"[^"]*"' \
    | sed 's/"name_value":"//; s/"$//' \
    | awk '{ gsub(/\\n/, "\n"); print }' \
    | tr 'A-Z' 'a-z' | sed 's/^\*\.//' \
    | grep -E "(^|\.)${DOMAIN_RE}\$" | sort -u)
  ct_total=$(echo "$CT_NAMES" | grep -c .)
  if [ "$ct_total" -gt 0 ]; then
    echo "Found $ct_total names in certificate logs."
    if [ "$ct_total" -gt "$MAX_CT" ]; then
      echo "Checking the first $MAX_CT (set MAX_CT=$ct_total to check them all)."
      CT_NAMES=$(echo "$CT_NAMES" | head -n "$MAX_CT")
    fi
  else
    echo "No names found (crt.sh may be slow or unavailable; re-run later, or set NO_CRTSH=1)."
  fi
  echo
fi

# --- Build the list of names to check --------------------------------------
NAMES=("$DOMAIN")
for s in "${DKIM_SELECTORS[@]}"; do NAMES+=("$s._domainkey.$DOMAIN"); done
for s in "${DEFAULT_SUBS[@]}"; do NAMES+=("$s.$DOMAIN"); done
for s in "${USER_SUBS[@]}"; do NAMES+=("${s%.}.$DOMAIN"); done
if [ -n "${WORDLIST:-}" ] && [ -f "$WORDLIST" ]; then
  while IFS= read -r s; do
    s="${s%%#*}"; s="$(echo "$s" | tr -d '[:space:]')"
    [ -n "$s" ] && NAMES+=("$s.$DOMAIN")
  done < "$WORDLIST"
fi
while IFS= read -r n; do [ -n "$n" ] && NAMES+=("$n"); done <<< "$CT_NAMES"
while IFS= read -r n; do [ -n "$n" ] && NAMES+=("$n"); done <<< "$AXFR_NAMES"
# lowercase + de-duplicate, keep order
mapfile -t NAMES < <(printf '%s\n' "${NAMES[@]}" | tr 'A-Z' 'a-z' | awk '!seen[$0]++')

CNAME_LOG=$(mktemp)
trap 'rm -f "$CNAME_LOG"' EXIT

# Query one type for one name on every server; print consistent/differs block.
# Returns 1 if no server had an answer.
compare_type() {
  local name="$1" t="$2" srv flags r any="" unique
  declare -A results=()
  for srv in "${SERVERS[@]}"; do
    # +norec against authoritative servers so we see their own data, not cache
    if echo "$ALL_NS" | grep -qx "$srv"; then flags="+norec"; else flags=""; fi
    r=$(dig $flags +noall +answer +time=3 +tries=1 "$t" "$name" @"$srv" 2>/dev/null \
        | awk '{ $2=""; print }' | sort)   # drop TTL so caches don't look "different"
    results["$srv"]="$r"
    [ -n "$r" ] && any=1
  done
  [ -z "$any" ] && return 1

  # Compare whole answer sets (one hash per server), not individual lines
  unique=$(for srv in "${SERVERS[@]}"; do printf '%s' "${results[$srv]}" | md5sum; done \
           | sort -u | wc -l)
  if [ "$unique" -le 1 ]; then
    echo "[$t] consistent across all servers:"
    echo "${results[${SERVERS[0]}]}" | sed 's/^/    /'
  else
    echo "[$t] !! DIFFERS between servers:"
    for srv in "${SERVERS[@]}"; do
      echo "  @ $srv"
      if [ -n "${results[$srv]}" ]; then
        echo "${results[$srv]}" | sed 's/^/    /'
      else
        echo "    (no answer)"
      fi
    done
  fi
  return 0
}

check_name() {
  local name="$1" t target final
  # Is this name a CNAME? A CNAME can't have other records alongside it, and
  # recursive resolvers follow it while authoritative servers don't — so
  # comparing other types would show false differences. Handle it separately.
  target=$(dig +norec +short +time=3 +tries=1 CNAME "$name" @"$FIRST_NS" 2>/dev/null | head -n1)
  [ -z "$target" ] && target=$(dig +short +time=3 +tries=1 CNAME "$name" @1.1.1.1 2>/dev/null | head -n1)

  if [ -n "$target" ]; then
    compare_type "$name" CNAME
    # Show where the chain finally ends up (via a public resolver)
    final=$(dig +short +time=3 +tries=1 A "$name" @1.1.1.1 2>/dev/null; \
            dig +short +time=3 +tries=1 AAAA "$name" @1.1.1.1 2>/dev/null)
    echo "    resolves via chain to:"
    if [ -n "$final" ]; then
      echo "$final" | sed 's/^/      /'
    else
      echo "      (nothing — target does not resolve; possible dangling CNAME)"
    fi
    printf '%s -> %s\n' "$name" "${target%.}" >> "$CNAME_LOG"
    return
  fi

  for t in "${TYPES[@]}"; do
    [ "$t" = CNAME ] && continue
    compare_type "$name" "$t"
  done
}

echo "=== Checking ${#NAMES[@]} names ==="
echo
for name in "${NAMES[@]}"; do
  # Quick existence check so we don't fire 16 types x N servers at names that
  # don't exist. Only skip when the authoritative server says NXDOMAIN.
  if [ "$name" != "$DOMAIN" ]; then
    status=$(dig +norec +noall +comments +time=3 +tries=1 TXT "$name" @"$FIRST_NS" 2>/dev/null \
             | grep -o 'status: [A-Z]*' | awk '{print $2}')
    [ "$status" = "NXDOMAIN" ] && continue
  fi

  block=$(check_name "$name")
  if [ -n "$block" ]; then
    echo "################ $name ################"
    echo "$block"
    echo
  fi
done

# --- CNAME summary ---------------------------------------------------------
echo "=== All CNAMEs found ==="
if [ -s "$CNAME_LOG" ]; then
  sort -u "$CNAME_LOG" | column -t 2>/dev/null || sort -u "$CNAME_LOG"
else
  echo "(none)"
fi
echo

echo "Note: DKIM selectors are arbitrary names chosen by your mail provider."
echo "If yours isn't found, look in a received email's DKIM-Signature header"
echo "for 's=<selector>' and run: $0 $DOMAIN <selector>._domainkey"
