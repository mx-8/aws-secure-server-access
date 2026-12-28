# Secure AWS Server Access & Backup Lab

I built this to rework a real problem from my last job. We had external contractors who needed to get onto some internal servers in AWS. They were on their own laptops, so we couldn't enrol them in Intune, and we didn't want to give them full VPN access either. My fix at the time was an EC2 bastion host, which I built and documented myself.

It did the job, but looking back it had weak spots. An SSH port was open to the outside, there were keys to hand out and rotate, and once someone was on the bastion we had very little visibility of what they did.

So this is how I'd solve the same problem today. No bastion, no SSH keys, no open ports and no VPN - I've also added an encrypted backup bucket and audit logging. The AWS resources are built with Terraform.

This is a lab, not a production system. I deployed it, tested it and tore it down.

![Architecture diagram](docs/architecture.png)

## How it works

1. The engineer signs in with `aws login`, which gives them short-lived credentials controlled by IAM. No access keys are stored on the laptop.
2. They start a session with Session Manager. The agent on the server keeps an outbound connection to Session Manager through three private VPC endpoints (`ssm`, `ssmmessages`, `ec2messages`).
3. The server sits in a private subnet with no internet gateway and no NAT. Its security group has no inbound rules at all, so nothing can connect to it. It only makes outbound HTTPS calls to the endpoints inside the VPC.
4. CloudTrail records the start of every session: who connected, when, from which IP and to which server. It doesn't record the commands typed inside the session (see [Known limits](#known-limits)). The logs go to a separate locked-down bucket.

## What's in it

**Network**
- VPC (10.0.0.0/16) with one private subnet
- No internet gateway or NAT, so there's no route to or from the internet
- Interface endpoints for Session Manager, with private DNS

**Server**
- Amazon Linux 2023 on a t3.micro
- Security group with zero inbound rules
- No public IP
- IMDSv2 enforced which protects the instance's temporary credentials
- Encrypted root volume
- IAM role with only `AmazonSSMManagedInstanceCore` attached

**Backup storage**
- S3 bucket with public access blocked
- AES-256 encryption and versioning, so an overwritten or deleted file can be recovered
- Bucket policy that rejects anything not sent over HTTPS
- Lifecycle rule that moves backups to Glacier after 30 days (S3 skips files under 128 KB by default) and clears out old versions after 90

**Audit**
- Multi-region CloudTrail trail
- Logs stored in their own bucket, separate from the backups
- Versioning on the log bucket, so an overwritten or deleted log can be recovered
- Log file validation turned on so you can tell if a log has been tampered with

**Account setup** (done by hand, not in this Terraform)
- Root user protected with MFA and not used for day-to-day work
- The workload runs in its own account, separate from the billing and identity accounts
- $5 budget alert

Everything Terraform creates that supports tags gets project, owner and "ManagedBy: Terraform".

## Why I made the choices I did

**Session Manager over a bastion.** A bastion is one more server to patch, it needs an open port, and you end up managing SSH keys. With Session Manager, access is just an IAM permission. You grant it or remove it the same way you would anything else, and every session start is logged automatically.

**VPC endpoints over a NAT gateway.** The server has to reach the Session Manager service somehow. A NAT gateway would work, but it would give the server a route to the whole internet, which it doesn't need. The endpoints only reach the specific AWS services required. They do cost money per hour each, so in a bigger environment I'd look at sharing them centrally across VPCs rather than putting them in every one.

**Audit logs in their own bucket.** Separate buckets mean access to the backups and access to the audit logs can be granted to different people. In this lab both sit in the same account, so an account admin can still reach both. In production I'd send the logs to a separate logging account.

**One Availability Zone.** This is a lab, so I kept it cheap. For production I'd spread the endpoints and the server across at least two AZs.

## Proof it works

**Connected with no internet access.** This is a shell on the server through Session Manager. I'm logged in as `ssm-user` with no SSH key involved, and `curl` to Google times out because there's no route out.

![Session Manager connection](screenshots/session.png)

**The session was logged.** The `StartSession` event in CloudTrail shows who started the session and when. I've blanked out the source IP and access key. The full event also names the server.

![CloudTrail StartSession event](screenshots/cloudtrail.png)

## Known limits

- **Commands aren't recorded.** CloudTrail shows that a session started, not what was typed. That needs Session Manager's own session logging to S3 or CloudWatch Logs, which isn't set up here.
- **Nothing writes backups yet.** The bucket and its protections are in place, but there's no backup job, and the server has no route or permission to reach the bucket.
- **Tamper-evident, not tamper-proof.** Log validation shows if a log was changed. It doesn't stop an admin deleting it. S3 Object Lock and a separate logging account would.
- **Easy teardown.** `force_destroy` is on for both buckets so `terraform destroy` works. I'd turn it off for anything real.
- **Small changes since the lab run.** Log bucket versioning, the failed-upload cleanup rule and the `aws_profile` variable were added after the screenshots. They pass `terraform validate` but haven't been deployed.

## Cost

This is roughly what it would cost per month if you left it running in eu-north-1. I worked it out from AWS pricing.

| Item                                         | Approx. per month |
| -------------------------------------------- | ----------------- |
| 3 VPC interface endpoints (one AZ)           | ~$23              |
| EC2 t3.micro plus 8 GB disk                  | ~$9               |
| S3 storage (nearly empty)                    | under $1          |
| CloudTrail (first copy of management events) | free              |
| **Total**                                    | **~$33**          |

I didn't leave it running. I built it, tested it, took the screenshots and ran `terraform destroy`, so the actual cost was a few cents.

Interestingly, the endpoints are the biggest cost here, more than the server itself. That's the trade-off for not having a NAT gateway or a public IP.

## What I'd add next

- **Session logging.** Record what happens inside each session, to close the visibility gap I had with the bastion.
- **Entra ID sign-in.** Hook IAM Identity Center up to Entra ID so people sign in with their work account and get access through Entra groups. I did a lot of Entra work in my last role, so this is the next thing I want to build.
- **GuardDuty and CloudWatch alarms.** Alerts for root logins, sign-ins from unusual locations and suspicious API calls.
- **Remote Terraform state.** Store state in S3 with locking, so more than one person can work on it safely.
- **AWS Backup.** Scheduled, policy-based backups of the server, plus a job that writes to the backup bucket.
- **Multi-AZ** for anything production.

## Running it yourself

You'll need Terraform 1.6 or later, AWS CLI v2, the Session Manager plugin, and an AWS CLI profile. It uses one called `lab` by default; set `aws_profile` to use another.

```bash
terraform init
terraform plan
terraform apply

# the exact connect command is printed after apply
aws ssm start-session --target <instance-id> --profile lab

# tear it all down when you're done
terraform destroy
```

## Files

| File                    | What's in it                               |
| ----------------------- | ------------------------------------------ |
| `providers.tf`          | Terraform and AWS provider setup           |
| `variables.tf`          | Region, AWS CLI profile and project name   |
| `network.tf`            | VPC, private subnet, VPC endpoints         |
| `compute.tf`            | EC2 instance, IAM role, security group     |
| `storage.tf`            | Backup bucket and its protections          |
| `logging.tf`            | CloudTrail and the audit log bucket        |
| `outputs.tf`            | Instance ID, connect command, bucket names |
| `docs/architecture.png` | Architecture diagram                       |
