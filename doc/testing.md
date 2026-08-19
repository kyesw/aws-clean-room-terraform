# Testing

Every root ships a plan-time test that runs against mocked providers: no
credentials, no API calls, nothing created. Run this before you touch an account.

```bash
terraform fmt -recursive -check

for root in examples/collaboration/creator \
            examples/collaboration/member \
            examples/id-mapping/creator \
            examples/id-mapping/member \
            examples/id-mapping/mapping \
            examples/lookalike; do
  terraform -chdir="$root" init
  terraform -chdir="$root" validate
  terraform -chdir="$root" test
done
```

All six should pass, 25 assertions in total: 3, 4, 5, 5, 2 and 6 in the order above.

The tests cover the one class of mistake `validate` cannot see — a `count` or
`for_each` depending on a value unknown until apply, such as a bucket name or a
KMS key ARN — and assert that the likeliest misconfigurations fail at plan rather
than halfway through an apply.

One gotcha: `terraform test` *also* reads `terraform.tfvars` when one is present,
so a test run can pass on your machine and fail on a colleague's. Keep each `run`
block self-contained, as the committed tests do.
