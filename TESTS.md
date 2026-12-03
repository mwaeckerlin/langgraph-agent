# Tests

The register maps tests to the numbers in [FEATURES.md](FEATURES.md). `npm test` runs the documentation contract, ownership contract, image contract and E2E suite. The documentation guard checks unique feature numbers, registered references and skip/xfail markers in the Python E2E files; it does not establish whether a registered assertion covers its feature.

## Runner ownership

`npm run test:ownership` invokes `tests/stack-ownership.sh`. Controlled Docker responses exercise the actual runner and image wrapper; the user and resource-label checks use rendered Compose configurations. These checks describe runner behavior, not a successful live API or image test.

- **F1** The runner preserves containers, idle volumes and networks with missing, foreign or mixed ownership, and preserves resources after failed discovery. Volume and network cases use project-label-only and name-only results independently; a name containing the project prefix in the middle is a separate preservation control. Genuinely owned resources are removed.
- **F4** Startup, application restart and final cleanup are checked separately. Failed startup or restart prevents the dependent client phase. Cleanup failures, failed image lookups and image-removal failures fail a successful run while preserving an existing failure status. A held checkout lock prevents another command from changing the stack.
- **F5** The no-database check requires successful status and log observations, a numeric non-zero process status and the original database-required message. Failed observations and a running process cannot count as refusal.
- **F8** The image wrapper builds and removes a private checkout image, without using the shared publication tag. Group interruption during build or checking preserves status 143 and removes its image. Labelled interpreter probes are found and removed by checked IDs after interruption; failed discovery or removal fails the contract.
- **F8** The interpreter control exercises process statuses 127, 126, 125 and 0. Only 127 establishes absence; a successful interpreter, an execution failure or a Docker failure cannot pass as a missing interpreter.
- **F4, F8** with-image_ends_its_cleanup_and_keeps_the_lock_through_a_second_signal, audit_ends_its_cleanup_and_keeps_the_lock_through_a_second_signal, image-contract_ends_its_cleanup_and_keeps_the_lock_through_a_second_signal, run-e2e_ends_its_cleanup_and_keeps_the_lock_through_a_second_signal: a first TERM reaches the command while a fake Docker call waits, a second TERM reaches its whole process group while the first removal after it runs. The removal must end, the checkout lock must stay held until then and be free afterwards, and the command must exit 143. The signals come from two nested `timeout` calls at 5 s and 12 s, with margins for a loaded machine.
- **F8** Rendered configuration checks require owner and queue labels on services, the `state` volume and default network. An explicit non-root `user:` takes precedence. Without one, helpers are checked against the final Dockerfile stage; the application fixtures inherit the unprivileged Python image. Root variants, missing final-stage users, JSON-command failures and non-root controls exercise the rule.

## End-to-end tests

`tests/run-e2e.sh` runs the client `tests/e2e/test_api.py` against a real PostgreSQL database.

The project and private image tags are derived from the checkout and held under its stack lock. Containers, the state volume and default network carry checkout-owner and machine-queue labels. Cleanup removes the owned test resources after checking discovery and ownership. The state volume retains the thread ID between the checks before and after the application restart within the same run.

- **F1** health_without_token — `/ok` answers without a token.
- **F2** graphs_listed_with_token, graph_from_graphs_dir_runs — `echo` and `upper`, copied into `GRAPHS_DIR` of a test image derived from the image under test, are listed, and `upper` runs.
- **F3** stateless_run_echo, unknown_graph_404 — a stateless run, and 404 for an unknown graph.
- **F4** thread_created, thread_run, thread_state_stored, unknown_thread_404, thread_state_survives_restart — a thread keeps its state in the database, also after the agent restarted (regression: the checkpointer was handed to `ainvoke()`, which ignores it, and no state was ever stored).
- **F5** database_from_password_secret, refuses_to_start_without_database — the database from the password secret, and no start without a database.
- **F6** graphs_refused_without_token, graphs_refused_with_wrong_token, run_refused_without_token, secret_key_accepted, secret_wins_over_environment, no_key_means_no_authentication — the token, where it comes from, and the open API without one.
- **F7** stateless_run_echo, thread_run — without `OPENAI_API_KEY` the echo graph answers locally (regression: the graph created the OpenAI client at import, which refuses an empty key, and the service did not start).
- **F7** llm_answers_with_configured_model — with the key from the secret `litellm_master_key`, the echo graph asks the local OpenAI compatible endpoint `fake-llm` for the model `LLM_MODEL` and returns its answer.

- **F10** health checks of `agent`, `agent-secret`, `agent-open` and `agent-llm`, which the runner starts at once against one database (regression: all but one died with «duplicate key value violates unique constraint checkpoint_migrations_pkey»).

## Image contract

- **F8** `tests/image-contract.sh`, invoked through `npm run test:image`, checks `/bin/sh`, `/bin/bash`, `/bin/busybox` and `/usr/bin/perl` as container entrypoints. The selected private image must exist, and process status 127 is required for each missing interpreter.

## Dependency audit

`npm run test:audit` runs `tests/audit.sh` through `tests/with-image.sh`, separately from `npm test`, and needs `jq` on the host. It lists every Python package of the private image built from this checkout, builds an image with pip-audit that runs as an unprivileged user, and audits `requirements.txt` as pip resolves it at that moment and the exact packages of the image. Both JSON reports, their messages and exit statuses and the package list stay in `build/audit/`. A reported vulnerability, a package pip-audit skipped and a missing report fail it. The audit image, its containers and the private image are removed at the end, also after an interruption.

## Workflow contract

- **F9** `tests/workflow-contract.sh` of `mwaeckerlin/scratch` checks that the reusable workflow selects the images a repository publishes; this repository calls it from `.github/workflows/docker.yml`.
