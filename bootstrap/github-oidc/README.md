# github-oidc (bootstrap)

One-time setup that lets the GitHub build workflow use AWS without stored
keys. Run it once from a laptop with admin credentials.

It creates:

- a **build role**, `golden-image-factory-github-build`, that only jobs in
  the `image-build` GitHub environment of this repository can assume. It
  can start and image temporary servers, but may only stop or delete
  servers, images and snapshots tagged `ManagedBy = golden-image-factory`,
  and may only add files to the evidence bucket (no read or delete).
- an **evidence bucket**, `golden-image-factory-evidence-<account-id>`:
  versioned, encrypted, public access blocked, HTTPS only, evidence kept
  for 365 days.

It reuses the account's GitHub OIDC provider, created by the
terraform-aws-platform bootstrap.

## Apply it

```bash
cd bootstrap/github-oidc
terraform init
terraform apply -var "github_oidc_subject_prefix=$(gh api repos/dupsy-hub/golden-image-factory/actions/oidc/customization/sub --jq .sub_claim_prefix)"
```

State stays local and is git-ignored.

Then create the environment, limited to the protected main branch, and
store the outputs where the workflow reads them:

```bash
gh api -X PUT repos/dupsy-hub/golden-image-factory/environments/image-build \
  -F 'deployment_branch_policy[protected_branches]=true' \
  -F 'deployment_branch_policy[custom_branch_policies]=false'
gh variable set AWS_BUILD_ROLE_ARN --body "$(terraform output -raw build_role_arn)"
gh variable set EVIDENCE_BUCKET --body "$(terraform output -raw evidence_bucket)"
```

Neither value is secret: the trust policy decides who can use the role.
