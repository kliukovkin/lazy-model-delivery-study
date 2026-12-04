# Scrubbing note - campaign VII (v10)

Scrubbed on a staged copy before the first `git add`, with the same categories
and labelled placeholders as `../SCRUBBING-NOTE.md`; values are not reproduced.

| category | placeholder | replacements | files |
| --- | --- | --- | --- |
| AWS CLI profile name | `REDACTED-AWS-PROFILE` | 1 | 1 |
| SSH private-key path (`*.pem`) | `REDACTED-KEY.pem` | 3 | 3 |
| EC2 key-pair name | `REDACTED-KEYPAIR` | 1 | 1 |
| Public IPv4 addresses of rig hosts | `REDACTED-PUBLIC-IP` | 10 | 3 |
| Security-group ID | `REDACTED-SG-ID` | 1 | 1 |
| Security-group name | `REDACTED-SG-NAME` | 2 | 1 |
| Subnet ID | `REDACTED-SUBNET-ID` | 2 | 2 |
| Absolute workstation paths | `$PROJECT` / `$HOME` | 3 | 2 |

**23 replacements.** Re-scanned afterwards across the whole directory, including
the gzipped registry access logs, all returning zero: the account ID, any
`arn:aws:` string, the profile / IAM user name, the key-pair name, any `*.pem`
path, `sg-` and `subnet-` IDs, the security-group name, `/Users/` paths,
`AKIA`-form keys, `aws_secret` / `aws_access_key`, private-key blocks, and any
IPv4 literal outside 172.31/16, 10/8, 172.17-19 (docker/kind), 127.0.0.1,
0.0.0.0 and 169.254.169.254. Kept, as in earlier campaigns: private `172.31.x.x`
addresses and instance / AMI / snapshot IDs.

All 35 `.sh` and 9 `.py` files parse after scrubbing (`bash -n`, `ast.parse`).
