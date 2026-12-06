# Scrubbing note - campaign X (v13)

Scrubbed on a staged copy before the first `git add`, with the same categories,
placeholders and re-scan as `../campaign-9-rescan-fix/SCRUBBING-v12.md`; values are
not reproduced.

| category | placeholder | replacements | files |
| --- | --- | --- | --- |
| AWS CLI profile name | `REDACTED-AWS-PROFILE` | 1 | 1 |
| SSH private-key path (`*.pem`) | `REDACTED-KEY.pem` | 3 | 3 |
| EC2 key-pair name | `REDACTED-KEYPAIR` | 1 | 1 |
| Public IPv4 addresses of rig hosts | `REDACTED-PUBLIC-IP` | 9 | 3 |
| Security-group ID | `REDACTED-SG-ID` | 1 | 1 |
| Security-group name | `REDACTED-SG-NAME` | 2 | 1 |
| Subnet ID | `REDACTED-SUBNET-ID` | 2 | 2 |
| Absolute workstation paths | `$PROJECT` / `$HOME` | 7 | 2 |

**26 replacements.** The re-scan of the whole directory, gzipped registry access logs
included, found none of: the account ID, `arn:aws:`, the profile / IAM user name,
the key-pair name, `*.pem` paths, `sg-` / `subnet-` IDs, the security-group name,
`/Users/` paths, `AKIA` keys, `aws_secret` / `aws_access_key`, private-key blocks,
or any IPv4 literal outside 172.31/16, 10/8, 172.17-19, 127.0.0.1, 0.0.0.0 and
169.254.169.254. Kept: private `172.31.x.x` addresses, instance / AMI IDs.

All 45 `.sh` and 19 `.py` files parse after scrubbing.

Not published: the model weights (never part of the artifact). `hub/` holds the
Hub API response, the file table derived from it and the header of shard 1, all
public metadata of the model.
