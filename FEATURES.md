# Features

Feature numbers remain stable. [TESTS.md](TESTS.md) lists the registered checks. The documentation guard checks the references and skip markers; it does not execute those checks or establish their behavioral coverage.

- **F1 — Health check.** `GET /ok` answers `{"status": "ok"}` without authentication.
- **F2 — Graphs from a directory.** Every Python module in `GRAPHS_DIR` (default `/app/graphs`) that exports `graph` is loaded at start under its `name`, with its `description`; `GET /graphs` lists them.
- **F3 — Stateless run.** `POST /runs` runs the named graph with the given input and configuration and returns its output; an unknown graph answers 404.
- **F4 — Threads with persistence.** `POST /threads` creates a thread id, `POST /threads/{id}/runs` runs a graph with the state kept in PostgreSQL, `GET /threads/{id}/state` returns the stored state, also after a restart; an unknown thread answers 404.
- **F5 — Database required.** `DATABASE_URI` supplies the connection. When it is empty, the `langgraph_db_password` secret, or `LANGGRAPH_DB_PASSWORD` when that file is absent, supplies a password for user and database `langgraph` on `db:5432`. Without a connection setting the service does not start.
- **F6 — Bearer token.** With a key configured, graph and thread endpoints require `Authorization: Bearer <key>`; the key comes from the secret `langgraph_api_key`, which takes precedence over `LANGGRAPH_API_KEY`. The health endpoint remains public. Without a key, clients can use graph and thread operations without authentication.
- **F7 — Local answer without LLM key.** The sample graph `echo` answers `[local-echo] <message>` when `OPENAI_API_KEY` is empty. With a key it asks the model `LLM_MODEL` at `OPENAI_BASE_URL`. The `litellm_master_key` secret, or `LITELLM_MASTER_KEY` when that file is absent, supplies the key only when `OPENAI_API_KEY` is absent; an explicitly empty value retains the local response.
- **F8 — Headless.** The image contains Python and the application, no shell.
- **F9 — Published for amd64 and arm64.** Every push builds the image natively for both architectures and publishes it under one tag on Docker Hub, with the reusable workflow of `mwaeckerlin/scratch`.
- **F10 — Several instances on one database.** Instances that start at the same moment against the same database migrate the checkpoint tables one after the other, so every one of them comes up.
