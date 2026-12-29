# SSH Targets Analysis

## Retrieval Metadata

- **Database**: `/var/lib/pmacct/peers.db`
- **Table**: `targets` (`port = 22`)
- **Retrieved at**: `2026-12-29 14:50:05 +0300`
- **Query**:

```sql
SELECT COUNT(*) AS count, version
FROM targets
GROUP BY version
ORDER BY count DESC, version ASC;
```

## Verification Summary

- **Total targets**: `1123` hosts across `106` distinct version strings.
- **Earlier pasted breakdown**: `1035` hosts across `41` version strings.
- **Reconciliation**: every one of the 41 previously listed version rows is still present with the same count. The current database additionally contains 65 rows totaling 88 hosts, mostly low-count/legacy or embedded-device variants.
- **Blank version string**: `97` hosts have an empty version value.
- **Port coverage**: all `1123` rows are on port `22`.

## Raw Breakdown (`count|version`)

```text
222|OpenSSH 9.6p1 Ubuntu 3ubuntu13.20
133|OpenSSH 8.9p1 Ubuntu 3ubuntu0.18
115|OpenSSH 10.2p1 Ubuntu 2ubuntu3.8
108|OpenSSH 10.0p2 Debian 7+deb13u4
97|
43|OpenSSH 10.6
30|OpenSSH 9.2p1 Debian 2+deb12u10
24|MikroTik RouterOS sshd
24|OpenSSH 9.2p1 Debian 2+deb12u7
14|OpenSSH 8.2p1 Ubuntu 4ubuntu0.13
13|OpenSSH 9.6p1 Ubuntu 3ubuntu13.18
13|OpenSSH 9.9
12|OpenSSH 7.6p1 Ubuntu 4ubuntu0.7
11|OpenSSH 8.4p1 Debian 5+deb11u7
10|Dropbear sshd
10|OpenSSH 10.0p2 Debian 7
10|OpenSSH 10.2p1 Ubuntu 2ubuntu3.5
10|OpenSSH 9.6p1 Ubuntu 3ubuntu13
9|OpenSSH 10.0p2 Debian 7+deb13u2
9|OpenSSH 7.4
9|OpenSSH 8.2
9|OpenSSH 9.6p1 Ubuntu 3ubuntu13.15
8|OpenSSH 9.6p1 Ubuntu 3ubuntu13.5
7|OpenSSH 8.9p1 Ubuntu 3ubuntu0.15
7|OpenSSH 9.6p1 Ubuntu 3ubuntu13.16
6|OpenSSH 8.0
6|OpenSSH 8.4p1 Debian 5+deb11u3
6|OpenSSH 9.2p1 Debian 2+deb12u3
6|OpenSSH 9.2p1 Debian 2+deb12u9
5|OpenSSH 8.4p1 Debian 5+deb11u4
5|OpenSSH 8.9p1 Ubuntu 3ubuntu0.13
5|OpenSSH 8.9p1 Ubuntu 3ubuntu0.14
5|OpenSSH 9.2p1
5|OpenSSH 9.6p1 Ubuntu 3ubuntu13.19
5|ProFTPD mod_sftp
4|Cisco SSH 1.25
4|OpenSSH 10.2p1 Ubuntu 2ubuntu3
4|OpenSSH 10.5p1 Ubuntu 1ubuntu3.1
4|OpenSSH 7.9p1 Debian 10+deb10u4
4|OpenSSH 9.2p1 Debian 2
4|OpenSSH 9.6p1 Ubuntu 3ubuntu13.14
4|OpenSSH for_Windows_9.5
3|OpenSSH 10.2
3|OpenSSH 10.2p1 Ubuntu 2ubuntu3.2
3|OpenSSH 8.7
3|OpenSSH 9.2p1 Debian 2+deb12u2
3|OpenSSH 9.2p1 Debian 2+deb12u5
2|HP Comware switch sshd 7.1.064
2|OpenSSH 6.0p1 Debian 4+deb7u6
2|OpenSSH 8.4p1 Debian 5
2|OpenSSH 8.4p1 Debian 5+deb11u1
2|OpenSSH 8.9p1 Ubuntu 3ubuntu0.10
2|OpenSSH 8.9p1 Ubuntu 3ubuntu0.11
2|OpenSSH 9.3
2|OpenSSH 9.8
2|OpenSSH 9.9p1 Ubuntu 3ubuntu3.2
2|OpenSSH for_Windows_8.1
1|AirTight WIPS sensor sshd
1|Clavister cOS sshd
1|Dropbear sshd 0.52
1|Dropbear sshd 2014.63
1|Dropbear sshd 2014.66
1|Dropbear sshd 2016.73
1|Dropbear sshd 2019.78
1|Dropbear sshd 2024.86
1|FortiSSH
1|HP Comware switch sshd 7.1.059
1|Linksys WRT45G modified dropbear sshd
1|OpenSSH 10.0
1|OpenSSH 10.2p1
1|OpenSSH 10.3
1|OpenSSH 10.6p2 Debian 1~bpo13+1
1|OpenSSH 5.3
1|OpenSSH 5.3p1 Debian 3ubuntu7.1
1|OpenSSH 5.5p1 Debian 6+squeeze1
1|OpenSSH 5.5p1 Debian 6+squeeze8
1|OpenSSH 6.0p1 Debian 4+deb7u2
1|OpenSSH 6.6.1p1 Debian 4~bpo70+1
1|OpenSSH 6.6.1p1 Ubuntu 2ubuntu2.3
1|OpenSSH 7.1
1|OpenSSH 7.2p2 Ubuntu 4ubuntu2.10
1|OpenSSH 7.2p2 Ubuntu 4ubuntu2.8
1|OpenSSH 7.3
1|OpenSSH 7.6p1 Ubuntu 4
1|OpenSSH 7.6p1 Ubuntu 4ubuntu0.3
1|OpenSSH 7.6p1 Ubuntu 4ubuntu0.5
1|OpenSSH 7.9
1|OpenSSH 7.9p1 Debian 10+deb10u2
1|OpenSSH 7.9p1 Debian 10+deb10u3
1|OpenSSH 7.9p1 Raspbian 10
1|OpenSSH 8.2p1 Ubuntu 4ubuntu0.11
1|OpenSSH 8.2p1 Ubuntu 4ubuntu0.12
1|OpenSSH 8.2p1 Ubuntu 4ubuntu0.5
1|OpenSSH 8.3p1 Ubuntu 1ubuntu0.1
1|OpenSSH 8.4
1|OpenSSH 8.4p1 Debian 5+deb11u5
1|OpenSSH 8.8
1|OpenSSH 8.9p1
1|OpenSSH 8.9p1 Ubuntu 3ubuntu0.16
1|OpenSSH 8.9p1 Ubuntu 3ubuntu0.17
1|OpenSSH 8.9p1 Ubuntu 3ubuntu0.4
1|OpenSSH 9.2p1 Debian 2+deb12u6
1|OpenSSH 9.6
1|OpenSSH 9.6p1 Ubuntu 3ubuntu13.13
1|OpenSSH 9.6p1 Ubuntu 3ubuntu13.8
1|OpenSSH 9.7
```

The row `97|` represents hosts with an empty version string.

## Aggregate Summary

### By implementation family

| Family | Hosts | Share |
|---|---:|---:|
| OpenSSH | 970 | 86.4% |
| Unknown / empty version | 97 | 8.6% |
| MikroTik RouterOS sshd | 24 | 2.1% |
| Dropbear (including Linksys variant) | 17 | 1.5% |
| ProFTPD mod_sftp | 5 | 0.4% |
| Cisco SSH | 4 | 0.4% |
| HP Comware switch sshd | 3 | 0.3% |
| Other embedded / appliance SSH | 2 | 0.2% |
| FortiSSH | 1 | 0.1% |

### OpenSSH major versions

| Major version | Hosts | Share of all hosts |
|---|---:|---:|
| OpenSSH 9.x | 387 | 34.5% |
| OpenSSH 10.x | 313 | 27.9% |
| OpenSSH 8.x | 225 | 20.0% |
| OpenSSH 7.x | 36 | 3.2% |
| OpenSSH 6.x | 5 | 0.4% |
| OpenSSH 5.x | 4 | 0.4% |

### Distribution / platform hints

| Group | Hosts | Share |
|---|---:|---:|
| Ubuntu OpenSSH | 611 | 54.4% |
| Debian OpenSSH | 245 | 21.8% |
| Non-OpenSSH implementations | 153 | 13.6% |
| OpenSSH with no distro suffix | 107 | 9.5% |
| Windows OpenSSH | 6 | 0.5% |
| Raspbian OpenSSH | 1 | 0.1% |

### Dominant package clusters

| Package family | Hosts | Share |
|---|---:|---:|
| `OpenSSH 9.6p1 Ubuntu 3ubuntu13*` | 280 | 24.9% |
| `OpenSSH 8.9p1 Ubuntu 3ubuntu0*` | 157 | 14.0% |
| `OpenSSH 10.2p1 Ubuntu 2ubuntu3*` | 132 | 11.8% |
| `OpenSSH 10.0p2 Debian 7*` | 127 | 11.3% |
| `OpenSSH 9.2p1 Debian 2*` | 77 | 6.9% |

The top four exact rows (`222`, `133`, `115`, `108`) account for 578 hosts, or 51.5% of the total.

## Insights

1. **The population remains overwhelmingly modern Ubuntu/Debian OpenSSH.** Ubuntu and Debian packages account for 856 hosts (76.2%), while OpenSSH 9.x/10.x together account for 700 hosts (62.3%). Four package families account for 696 hosts (62.0%).
2. **The large clusters are current-looking distro revisions.** The biggest single rows are `OpenSSH 9.6p1 Ubuntu 3ubuntu13.20` (222), `OpenSSH 8.9p1 Ubuntu 3ubuntu0.18` (133), `OpenSSH 10.2p1 Ubuntu 2ubuntu3.8` (115), and `OpenSSH 10.0p2 Debian 7+deb13u4` (108). Distro patch suffixes represent backported security fixes, so the upstream version alone is not a vulnerability verdict.
3. **The legacy tail is still small, but the expanded snapshot adds older systems.** OpenSSH 7.x is 36 hosts (3.2%), and OpenSSH 5.x/6.x adds 9 hosts (0.8%). The current snapshot also includes old embedded/appliance strings such as Cisco SSH, HP Comware, FortiSSH, AirTight, Clavister, and old Dropbear releases.
4. **The main exposure is password-capable SSH, not version age alone.** The data is dominated by modern SSH builds with password authentication available; credential hygiene, access restriction, rate limiting, and key-only authentication matter more broadly than version-specific exploit assumptions.
5. **The long tail is substantial but tiny by host count.** There are 106 distinct version strings, with 64 rows containing 3 or fewer hosts (84 hosts total). These are likely heterogeneous embedded devices, appliances, custom builds, or old installations.
6. **Unknown banners deserve separate classification.** The 97 hosts with an empty version string still passed the password-capable check; they may have hidden banners, unsupported/custom SSH implementations, or incomplete fingerprinting.
