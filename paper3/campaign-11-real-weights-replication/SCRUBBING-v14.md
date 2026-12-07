# Scrubbing note - campaign XI (v14)

Scrubbed on a staged copy before the first `git add`, with the same categories,
placeholders and re-scan as `../campaign-10-real-weights/SCRUBBING-v13.md`; values
are not reproduced.

| category | placeholder | replacements | files |
| --- | --- | --- | --- |
| AWS CLI profile name | `REDACTED-AWS-PROFILE` | 1 | 1 |
| SSH private-key path (`*.pem`) | `REDACTED-KEY.pem` | 3 | 3 |
| EC2 key-pair name | `REDACTED-KEYPAIR` | 1 | 1 |
| Public IPv4 addresses of rig hosts | `REDACTED-PUBLIC-IP` | 10 | 3 |
| Security-group ID | `REDACTED-SG-ID` | 1 | 1 |
| Security-group name | `REDACTED-SG-NAME` | 2 | 1 |
| Subnet ID | `REDACTED-SUBNET-ID` | 2 | 2 |
| Absolute workstation paths | `$PROJECT` / `$HOME` | 12 | 4 |

**32 replacements.** The re-scan of the whole directory, gzipped registry access logs
and the build record included, found none of: the account ID, `arn:aws:`, the
profile / IAM user name, the key-pair name, `*.pem` paths, `sg-` / `subnet-` IDs, the
security-group name, `/Users/` paths, `AKIA` keys, `aws_secret` / `aws_access_key`,
private-key blocks, or any IPv4 literal outside 172.31/16, 10/8, 172.17-19,
127.0.0.1, 0.0.0.0 and 169.254.169.254. Kept: private `172.31.x.x` addresses,
instance / AMI IDs.

All 50 `.sh` and 21 `.py` files parse after scrubbing. The model weights are not
part of the artifact; `BUILD-RECORD/` holds the registry's build record (download
log, per-file verification, Dockerfile, layer list, conversion log, eStargz
manifest, loader build) copied off the host before the first trial.
