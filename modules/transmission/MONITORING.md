# Transmission Traffic Shaping Monitoring Manual

Operator commands for inspecting the static tc egress shaper on the host. These commands are read-only.

Defaults assumed below (adjust if your module inputs differ):

```bash
IFACE=enp3s0
PEER_PORT=51414
BUCKET_COUNT=1024
export IFACE PEER_PORT BUCKET_COUNT
```

Traffic is shaped only for IPv4 TCP egress whose source port is `PEER_PORT` (`51414`). Outbound-initiated Transmission connections use ephemeral local ports and are intentionally outside the shaper.

The default hierarchy is:

- Root: `prio` handle `1:`; band `1:1` is unshaped, matching traffic goes to band `1:2`.
- Band `1:2`: HTB handle `2:`, aggregate class `2:1` (default cap `300 Mbit/s`).
- `cls_flow` on parent `2:` hashes destination IPv4 with `divisor 1024` and `baseclass 2:100`.
- Bucket HTB classes and TBF leaves use contiguous hexadecimal handles `2:100..2:4ff`. For a different `traffic_shaping_buckets`, the range is `2:100..2:<0x100+BUCKET_COUNT-1>`.

Each bucket has its own TBF with sustained rate `traffic_shaping_rate_kbit` (default `256 kbit/s`) and burst `traffic_shaping_burst_mb` (default `8 MiB`), plus a bounded `64 KiB` queue.

Kernel notes:

- `tc` exposes cumulative bucket bytes/packets, drops, and overlimits, but **not** exact remaining TBF tokens.
- `cls_flow` does not expose its random hash seed, so an individual destination IP cannot be mapped directly to a bucket from userspace.
- A fresh or long-idle bucket starts with up to its full burst (`8 MiB` default). At `256 kbit/s`, refilling `8 MiB` takes `8388608 / 32000 = 262` seconds.
- `direct_packets_stat` on HTB may be nonzero from packets during the brief hierarchy build, but it must not keep increasing. Any increase means traffic is hitting the HTB direct queue and bypassing the bucket TBFs.

## 1. Hierarchy and filters

```bash
sudo tc qdisc show dev "$IFACE"
sudo tc filter show dev "$IFACE" parent 1:
sudo tc filter show dev "$IFACE" parent 2:
```

Expected key lines:

- root `qdisc prio 1:`
- `qdisc htb 2: parent 1:2 ...`
- top filter matching IPv4 protocol `6` and source port `51414` with `flowid 1:2`
- flow filter with `hash keys dst divisor 1024 baseclass 2:100`

## 2. Verify contiguous bucket classes

```bash
sudo tc -j class show dev "$IFACE" \
  | jq -r '.[] | select(.class=="htb" and .handle!="2:1") | .handle' \
  | python3 -c '
import os, sys
n = int(os.environ.get("BUCKET_COUNT", "1024"))
hs = [line.strip() for line in sys.stdin if line.strip()]
vals = [int(h.split(":", 1)[1], 16) for h in hs]
expected = set(range(0x100, 0x100 + n))
present = set(vals)
print(
    "count=%d contiguous=%s min=0x%x max=0x%x missing=%s extra=%s"
    % (
        len(vals),
        present == expected,
        min(vals) if vals else 0,
        max(vals) if vals else 0,
        ["0x%x" % v for v in sorted(expected - present)[:10]],
        ["0x%x" % v for v in sorted(present - expected)[:10]],
    )
)
'
```

Expected for defaults: `count=1024 contiguous=True min=0x100 max=0x4ff missing=[] extra=[]`.

A nonzero `missing` count means some `cls_flow` targets do not exist and those flows can fall back to HTB's direct queue.

## 3. Check the HTB direct-queue bypass counter

```bash
sudo tc -s -j qdisc show dev "$IFACE" \
  | jq '.[] | select(.kind=="htb")
        | {handle, parent, direct_packets_stat: .options.direct_packets_stat,
           bytes, packets, drops, overlimits, backlog, qlen}'
```

Check that `direct_packets_stat` is stable over time:

```bash
direct_sample() {
  sudo tc -s -j qdisc show dev "$IFACE" \
    | jq -r '.[] | select(.kind=="htb") | .options.direct_packets_stat'
}
a=$(direct_sample)
sleep 5
b=$(direct_sample)
printf 'direct_packets_stat: %s -> %s (delta=%s)\n' "$a" "$b" "$((b - a))"
```

The delta must be `0`. A growing counter indicates traffic bypassing the bucket TBFs.

## 4. Top active buckets (cumulative counters)

This sorts by cumulative bytes since the hierarchy was installed. A bucket with bytes does not necessarily have recent traffic; use the delta view in section 5 for current activity.

```bash
sudo tc -s -j qdisc show dev "$IFACE" \
  | jq -r '
      [ .[] | select(.kind=="tbf" and ((.bytes // 0) > 0))
        | {bucket: .parent, bytes: (.bytes // 0), packets: (.packets // 0),
           drops: (.drops // 0), overlimits: (.overlimits // 0)} ]
      | sort_by(-.bytes)[:20]
      | (["bucket","bytes","packets","drops","overlimits"] | @tsv),
        (.[] | [.bucket, .bytes, .packets, .drops, .overlimits] | @tsv)
    ' | column -t
```

## 5. Bucket rate deltas (current activity)

Define this read-only shell function in your monitoring shell, then call it with an interval in seconds:

```bash
tc_bucket_delta() {
  local interval="${1:-10}" before after
  before=$(sudo tc -s -j qdisc show dev "$IFACE" \
    | jq -c '[.[] | select(.kind=="tbf")
              | {bucket: .parent, bytes: (.bytes // 0), packets: (.packets // 0),
                 drops: (.drops // 0), overlimits: (.overlimits // 0)}]')
  sleep "$interval"
  after=$(sudo tc -s -j qdisc show dev "$IFACE" \
    | jq -c '[.[] | select(.kind=="tbf")
              | {bucket: .parent, bytes: (.bytes // 0), packets: (.packets // 0),
                 drops: (.drops // 0), overlimits: (.overlimits // 0)}]')
  jq -nr --argjson before "$before" --argjson after "$after" --argjson dt "$interval" '
    ($before | map({key: .bucket, value: .}) | from_entries) as $a
    | ($after  | map({key: .bucket, value: .}) | from_entries) as $b
    | [ $b | keys[] as $k
        | ($b[$k]) as $n
        | ($a[$k] // {bytes:0, packets:0, drops:0, overlimits:0}) as $o
        | {bucket: $k,
           rate_mbit: (((($n.bytes - $o.bytes) * 8) / $dt) / 1000000),
           bytes_delta: ($n.bytes - $o.bytes),
           packets_delta: ($n.packets - $o.packets),
           drops_delta: ($n.drops - $o.drops),
           overlimits_delta: ($n.overlimits - $o.overlimits)} ]
    | sort_by(-.rate_mbit)
    | (["bucket","rate_mbit","bytes_delta","packets_delta","drops_delta","overlimits_delta"] | @tsv),
      (.[] | [.bucket, ((.rate_mbit * 1000 | round) / 1000), .bytes_delta,
              .packets_delta, .drops_delta, .overlimits_delta] | @tsv)
  ' | column -t
}

tc_bucket_delta 10 | head -20
```

Interpretation:

- `overlimits_delta == 0` with `rate_mbit` well above the configured sustained rate usually means the bucket is still spending its initial/refilled burst.
- Once burst tokens are depleted, a bucket should settle near the configured sustained rate (default about `0.256 Mbit/s`) and `overlimits_delta` should increase as packets wait for tokens.
- `drops_delta > 0` means the bucket queue limit (`64 KiB` default) overflowed; this is packet loss, whereas overlimits are token-delay events.
- The sum of active bucket rates approaching the aggregate cap (`300 Mbit/s` default) can also cause the HTB aggregate class to limit total shaped traffic.

## 6. Effective shaper configuration summary

```bash
sudo tc -s -j qdisc show dev "$IFACE" \
  | jq '{
      root: ([.[] | select(.root == true)][0] | {kind, handle, root}),
      htb: ([.[] | select(.kind=="htb")][0]
            | {handle, parent, r2q: .options.r2q, default: .options.default,
               direct_packets_stat: .options.direct_packets_stat, bytes, packets}),
      tbf_count: ([.[] | select(.kind=="tbf")] | length),
      ever_active_buckets: ([.[] | select(.kind=="tbf" and ((.bytes // 0) > 0))] | length),
      effective_tbf: ([.[] | select(.kind=="tbf")][0]
                      | {rate_bytes_per_sec: .options.rate,
                         burst_bytes: .options.burst,
                         limit_bytes: .options.limit})
    }'
```

Expected defaults:

- `tbf_count` = `1024`
- `rate_bytes_per_sec` = `32000` (`256 kbit/s`)
- `burst_bytes` = `8388608` (`8 MiB`)
- `limit_bytes` = `65536` (`64 KiB`)

## 7. Peer connections and shaped vs unshaped traffic

Show shaped (local source port `51414`) established Transmission connections:

```bash
sudo ss -Htnpi state established "( sport = :$PEER_PORT )" | head -60
```

Count shaped vs ephemeral Transmission connections:

```bash
sudo ss -Htnp state established \
  | awk '/transmission-da/ {
      split($3, a, ":");
      if (a[length(a)] == ENVIRON["PEER_PORT"]) shaped++;
      else unshaped++;
    }
    END { printf "shaped(source_port=%s)=%d unshaped(ephemeral)=%d\n",
                 ENVIRON["PEER_PORT"], shaped+0, unshaped+0 }'
```

Watch a specific peer IP and inspect its local port:

```bash
sudo ss -Htnpi state established | grep -F '206.83.119.239'
```

- Local address `192.168.0.38:51414 -> <peer>:<port>`: matched by the shaper. High speed can occur only while the destination bucket is spending its `8 MiB` burst, then it should fall to the sustained rate.
- Local address `192.168.0.38:<other-port> -> <peer>:<port>`: outbound-initiated connection on an ephemeral local port; not matched by the source-port filter and intentionally unshaped.
- Inbound data from a peer to the host is not shaped by this egress hierarchy.

To correlate a peer's current egress speed with sockets, sample `bytes_sent` from `ss -Htnpi` for two intervals, or use the bucket delta view in section 5 for aggregate bucket activity. Exact destination-IP-to-bucket mapping is not exposed by `cls_flow`; the bucket view shows all shaped aggregate traffic for the configured source port.

## 8. Quick one-shot health check

```bash
echo "== root/filters =="
sudo tc qdisc show dev "$IFACE" | head -5
sudo tc filter show dev "$IFACE" parent 2: | head -5

echo "== direct queue =="
sudo tc -s -j qdisc show dev "$IFACE" \
  | jq '.[] | select(.kind=="htb")
        | {direct_packets_stat: .options.direct_packets_stat, bytes, packets, drops, overlimits}'

echo "== bucket classes =="
sudo tc -j class show dev "$IFACE" \
  | jq -r '.[] | select(.class=="htb" and .handle!="2:1") | .handle' \
  | wc -l

echo "== active bucket delta (5s) =="
# Requires tc_bucket_delta from section 5 to be defined in this shell.
tc_bucket_delta 5 | head -15
```
