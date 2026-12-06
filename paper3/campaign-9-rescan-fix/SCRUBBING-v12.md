# Scrubbing note - campaign IX (v12)

Scrubbed on a staged copy before the first `git add`, with the same categories,
placeholders and re-scan as `../campaign-8-shared-partition-lossy/SCRUBBING-v11.md`;
values are not reproduced.

| category | placeholder | replacements | files |
| --- | --- | --- | --- |
| AWS CLI profile name | `REDACTED-AWS-PROFILE` | 1 | 1 |
| SSH private-key path (`*.pem`) | `REDACTED-KEY.pem` | 3 | 3 |
| EC2 key-pair name | `REDACTED-KEYPAIR` | 1 | 1 |
| Public IPv4 addresses of rig hosts | `REDACTED-PUBLIC-IP` | 10 | 3 |
| Security-group ID | `REDACTED-SG-ID` | 1 | 1 |
| Security-group name | `REDACTED-SG-NAME` | 2 | 1 |
| Subnet ID | `REDACTED-SUBNET-ID` | 2 | 2 |
| Absolute workstation paths | `$PROJECT` / `$HOME` | 17 | 2 |

**37 replacements** (two passes: the first pass was given the rig's public
addresses as one argument and replaced none of them; its re-scan flagged both,
and the second pass replaced all ten). The final re-scan of the whole directory,
gzipped registry access logs included, found none of: the account ID,
`arn:aws:`, the profile / IAM user name, the key-pair name, `*.pem` paths, `sg-` /
`subnet-` IDs, the security-group name, `/Users/` paths, `AKIA` keys,
`aws_secret` / `aws_access_key`, private-key blocks, or any IPv4 literal outside
172.31/16, 10/8, 172.17-19, 127.0.0.1, 0.0.0.0 and 169.254.169.254. Kept: private
`172.31.x.x` addresses, instance / AMI IDs.

All 41 `.sh` and 13 `.py` files parse after scrubbing.

## Excluded for size only

- `results/v12/G1/g1-strace.txt.gz` (176 MB, 4,299,363 lines; above the hosting
  limit). Its per-second summary `g1-strace-per-second.csv` (calls, total and
  maximum duration per system call, made by `scripts-as-run/86-v12-strace-summary.py`)
  is published in its place; `g1-strace-slow.txt` (calls >= 0.1 s) is published and
  empty. `g1-pidstat.txt` is published gzipped.
