# What Terraform cannot do here

These are runtime APIs with no CloudFormation or Terraform representation, by
design — they are operations, not infrastructure:

- Running queries and jobs (`StartProtectedQuery`, `StartProtectedJob`)
- Privacy budget *consumption* (the template is declarative; spend is not)
- Approving collaboration change requests
- ID mapping job runs
- Lookalike modelling beyond the training dataset: `AudienceModel`,
  `ConfiguredAudienceModel`, its collaboration association, and audience
  generation — none has a CloudFormation resource type
- Custom modelling beyond the algorithm and its association: `MLInputChannel`,
  `TrainedModel`, inference jobs

For the checks you want immediately after an apply, the roots emit ready-made CLI
commands as outputs: `member_status_command` (creator),
`verify_collaboration_command` and `list_invitations_command` (member),
`populate_command` with `job_status_command` (id-mapping), and `next_steps`
(lookalike).

Running a protected query is not among them, because it is the one runtime
operation you will do repeatedly rather than once. Use
[`examples/client/`](../examples/client/), and write the SQL against the names in
`associated_table_names`.
