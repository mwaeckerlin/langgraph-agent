# LangGraph Agent architecture

| Entry | Value |
| --- | --- |
| Reader | Administrators who run the agent API, developers who change it or add graphs |
| Subject | The image `mwaeckerlin/langgraph-agent`, its sample stack and its build |
| Basis | [FEATURES.md](FEATURES.md), [TESTS.md](TESTS.md), [README.md](README.md), `Dockerfile`, `docker-compose.yml`, `app/` |
| Date | 2026-12-01 |

## 1. Introduction and Goals

### 1.1 Requirements Overview

The image runs graphs of the [agent framework](#agent-framework) as a REST API, with the state of a thread kept in the [database](#database). The user story:

1. The administrator sets `DATABASE_URI`, or the secret `langgraph_db_password`; without a database the service does not start (F5).
2. He sets a key in the secret `langgraph_api_key` or in `LANGGRAPH_API_KEY`; without a key the API is open to everybody (F6).
3. He puts graph modules into `GRAPHS_DIR`; `GET /graphs` lists them (F2).
4. A client, such as the [workflow automation](#workflow-automation) of the sample stack, runs a graph without state with `POST /runs`, or on a thread whose state survives a restart (F3, F4).
5. The sample graph `echo` asks the model `LLM_MODEL` at the [LLM endpoint](#llm-endpoint), and answers locally while no key is set (F7).

![langgraph-agent user story](langgraph-agent-user-story.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml langgraph-agent-user-story
hide empty description
state "Database configured" as db
state "Start refused" as refused
state "Graphs loaded" as loaded
state "Run answered" as run
state "Thread stored" as thread
[*] --> db : DATABASE_URI or\nlanggraph_db_password
[*] --> refused : no database
db --> loaded : modules in GRAPHS_DIR
loaded --> run : POST /runs
loaded --> thread : POST /threads/{id}/runs
thread --> thread : restart, GET state
refused --> [*]
@enduml
```

</details>

### 1.2 Quality Goals

| # | Goal | Measured by |
| --- | --- | --- |
| 1 | The state of a thread survives a restart | the end-to-end test restarts the agent between two runs (F4) |
| 2 | Several instances start against one database | four agents start at the same moment and all turn healthy (F10) |
| 3 | The image carries no shell | the image contract (F8) |
| 4 | The service works without an LLM key | the echo graph answers locally (F7) |

### 1.3 Stakeholders

| Who | Expects |
| --- | --- |
| Administrator | a self-hosted API without registration or runtime licence |
| Client, such as a workflow of the [workflow automation](#workflow-automation) | a small REST API with a bearer token |
| Graph author | a directory for modules that export `graph`, with optional `name` and `description`; the filename supplies the name when omitted, and the description defaults to empty |

## 2. Architecture Constraints

| Constraint | Consequence |
| --- | --- |
| Images of the family come from `mwaeckerlin/…` | build on `mwaeckerlin/python-build`, runtime on the [headless](#headless) `mwaeckerlin/python` |
| Thread state needs a [database](#database) | the service refuses to start without one |
| The API key secret of the [container orchestrator](#container-orchestrator) wins over the environment | `app/auth.py` reads `langgraph_api_key` before `LANGGRAPH_API_KEY`; the database and model key follow their separate precedence rules |
| Images are built and published by the [shared workflow](#shared-workflow) | the caller holds no build logic |

## 3. Context and Scope

### 3.1 Business Context

![langgraph-agent context](langgraph-agent-context.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml langgraph-agent-context
left to right direction
actor "Client" as client
node "langgraph-agent" as agent
database "[[#database Database]]" as db
node "[[#llm-endpoint LLM endpoint]]" as llm
node "[[#workflow-automation Workflow automation]]" as automation
client --> agent : REST, bearer token
automation --> agent : REST, bearer token
agent --> db : checkpoints
agent --> llm : chat completions
@enduml
```

</details>

| Partner | Exchanged |
| --- | --- |
| Client | graph runs, threads and their state, as JSON over HTTP |
| [Database](#database) | the checkpoint tables of the [agent framework](#agent-framework) |
| [LLM endpoint](#llm-endpoint) | chat completions at `OPENAI_BASE_URL` with `OPENAI_API_KEY` |
| [Workflow automation](#workflow-automation) | the sample workflow `n8n-sample-workflow.json`, which calls the API through three webhooks |

### 3.2 Technical Context

| Interface | Protocol | Default |
| --- | --- | --- |
| API | HTTP | port 8000; the sample stack publishes it as 8583 |
| Health | `GET /ok` without authentication | `{"status": "ok"}` |
| [Database](#database) | PostgreSQL protocol | `DATABASE_URI`, or user and database `langgraph` on host `db` |
| [LLM endpoint](#llm-endpoint) | HTTPS, OpenAI-compatible | `OPENAI_BASE_URL`, model `LLM_MODEL` `gpt-4o-mini` |

## 4. Solution Strategy

| Goal | Answer |
| --- | --- |
| State across restarts | the checkpointer of the [agent framework](#agent-framework) on the [database](#database), handed to the compiled graph of every thread run |
| Several instances | the migration of the checkpoint tables runs under a session-level advisory lock, the other instances wait for it |
| No shell | the runtime image carries the [language runtime](#language-runtime) and the application only |
| No LLM key | the echo graph creates the client only when a key is set |

## 5. Building Block View

### 5.1 Whitebox Overall System

![langgraph-agent building blocks](langgraph-agent-building-blocks.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml langgraph-agent-building-blocks
package "mwaeckerlin" {
  package "langgraph-agent" {
    component "Server" as server
    component "Authentication" as auth
    component "Graph loader" as loader
    component "Secrets" as secrets
    folder "GRAPHS_DIR" as graphs
  }
}
package "Database" {
  component "[[#database checkpoints]]" as db
}
server --> auth
server --> loader
auth --> secrets
loader --> graphs
server --> db
@enduml
```

</details>

| Block | Source | Responsibility |
| --- | --- | --- |
| Server | `app/server.py`, `app/models.py` | the endpoints, the connection pool, the checkpointer and its migration under the advisory lock |
| Authentication | `app/auth.py` | compares the bearer token with the key; without a key every request passes |
| Graph loader | `app/graph_loader.py` | loads every module of `GRAPHS_DIR` that exports `graph` |
| Secrets | `app/auth.py`, `app/server.py` | read `langgraph_api_key`, `litellm_master_key` and `langgraph_db_password` from `/run/secrets`; `app/secrets.py` contains a separate helper that these startup paths do not call |
| Graphs | `graphs/echo.py` | the sample graph, with a local answer without a key |

## 6. Runtime View

### 6.1 A Thread Run

![langgraph-agent thread run](langgraph-agent-thread-run.svg)

<details>
<summary>PlantUML source</summary>

```plantuml
@startuml langgraph-agent-thread-run
actor Client
participant "Server" as server
participant "Graph" as graph
database "[[#database Database]]" as db
Client -> server : POST /threads
server -> Client : thread id
Client -> server : POST /threads/{id}/runs\nAuthorization: Bearer
server -> graph : compiled with the checkpointer
graph -> db : read state, write checkpoint
graph -> server : output
server -> Client : output
Client -> server : GET /threads/{id}/state
server -> db : latest checkpoint
server -> Client : state
@enduml
```

</details>

### 6.2 Start of Several Instances

Every instance asks for the advisory lock with `pg_try_advisory_lock` and waits between attempts. The first one runs the migration of the checkpoint tables and releases the lock; the others find the tables in place.

## 7. Deployment View

### 7.1 Sample Stack

| Service | Image | Published |
| --- | --- | --- |
| `db` | `postgres:latest` | nothing |
| `n8n` | `n8nio/n8n:latest` | port 5678 |
| `langgraph-agent` | `mwaeckerlin/langgraph-agent` | port 8583 to 8000 |

The values of the stack come from `.env`; `.env.example` lists them.

### 7.2 Build and Publishing

The [shared workflow](#shared-workflow) builds the image on every push to `master`, on a schedule when a parent image changed, and once a week, runs `npm test` per architecture, and publishes it for amd64 and arm64 to the [image registry](#image-registry).

## 8. Cross-cutting Concepts

### 8.1 Security

- Without a key the API is open to everybody who reaches the port, including graph runs that call the [LLM endpoint](#llm-endpoint) on the account of the operator.
- The secret `langgraph_api_key` wins over `LANGGRAPH_API_KEY`, so a key in the environment cannot override the one of the [container orchestrator](#container-orchestrator).
- `DATABASE_URI` takes precedence over `langgraph_db_password`. The secret `litellm_master_key` supplies `OPENAI_API_KEY` only when that environment variable is absent; an explicitly empty variable still takes precedence.
- When their secret files are absent, `LANGGRAPH_DB_PASSWORD` and `LITELLM_MASTER_KEY` supply the corresponding values. The same connection and model-key precedence rules apply.

### 8.2 Tests

`npm test` runs the documentation contract, runner ownership contract, private-image contract and E2E suite. The E2E stack uses a real [database](#database), four agents in different configurations, a local OpenAI-compatible endpoint, an application restart and a start without database. [TESTS.md](TESTS.md) maps the checks to their features.

Each checkout uses a private E2E project and application, graph-fixture and client image tags, held under a stack lock. Services, the state volume and default network carry owner and queue labels. Cleanup requires successful discovery and matching ownership, including both project-label and exact project-prefix observations for volumes and networks. Foreign or unlabelled resources remain. Cleanup failures fail a successful run while preserving an earlier failure status.

The image contract builds its own private image and registers cleanup before the build. Interpreter probes carry a check-run label and are removed by checked IDs, including after interruption. Only process status 127 establishes a missing interpreter. The controlled ownership suite tests these paths and the precedence of explicit Compose users over inherited final-stage users; it complements the actual image and API tests.

## 9. Architecture Decisions

| # | Decision | Reason | Cost |
| --- | --- | --- | --- |
| 9.1 | A small API of its own instead of the hosted platform runtime | no registration and no runtime licence | no control plane, no managed orchestration |
| 9.2 | Fail fast without a [database](#database) | threads without persistence would lose their state silently | a database for every installation |
| 9.3 | Migration under an advisory lock | instances started together died on a duplicate key | one extra connection during the start |

## 10. Quality Requirements

### 10.1 Quality Scenarios

| # | Stimulus | Expected reaction | Test |
| --- | --- | --- | --- |
| 10.1.1 | the agent restarts between two runs of a thread | the state is still there | `thread_state_survives_restart` |
| 10.1.2 | four agents start at the same moment | all turn healthy | the health checks of `agent`, `agent-secret`, `agent-open`, `agent-llm` |
| 10.1.3 | a request with a wrong token | 401 | `graphs_refused_with_wrong_token` |
| 10.1.4 | no database configured | the service does not start | `refuses_to_start_without_database` |

## 11. Risks and Technical Debt

### 11.1 Risks

| Risk | Effect | What reduces it |
| --- | --- | --- |
| The sample stack sets `LANGGRAPH_API_KEY` to `local_langgraph_api_key` by default | a stack started as it stands accepts a published key | a key in `.env` or a secret; the sample stack keeps the default so that `npm start` runs without a configuration on a development machine, and a deployment sets its own key |
| Default passwords of the [database](#database) in the sample stack | the same for the database | values in `.env` |

### 11.2 Technical Debt

- The sample stack runs the [database](#database) and the [workflow automation](#workflow-automation) from images outside the family.

## 12. Glossary

### 12.1 Terms

| Term | Meaning |
| --- | --- |
| <a id="headless"></a>Headless | an image without a shell, without busybox and without perl |
| <a id="shared-workflow"></a>Shared workflow | `mwaeckerlin/scratch/.github/workflows/docker-image.yml`, called by `.github/workflows/docker.yml`, running on the [CI service](#ci-service) |

### 12.2 Logical Designations

<table>
<thead><tr><th>Logical designation</th><th>Description</th><th>Company in the UK</th><th>Company in Switzerland</th></tr></thead>
<tbody>
<tr><td><a id="agent-framework"></a>Agent framework</td><td>LangGraph, the library whose graphs the API runs, with its PostgreSQL checkpointer</td><td colspan="2">LangChain, Inc.</td></tr>
<tr><td><a id="database"></a>Database</td><td>PostgreSQL, which keeps the checkpoints</td><td colspan="2">PostgreSQL Global Development Group</td></tr>
<tr><td><a id="llm-endpoint"></a>LLM endpoint</td><td>any OpenAI-compatible API, such as OpenRouter, OpenAI or LiteLLM</td><td colspan="2">OpenRouter, Inc.; OpenAI OpCo, LLC; BerriAI, Inc.</td></tr>
<tr><td><a id="workflow-automation"></a>Workflow automation</td><td>n8n in the sample stack</td><td colspan="2">n8n GmbH</td></tr>
<tr><td><a id="language-runtime"></a>Language runtime</td><td>Python in <code>mwaeckerlin/python</code></td><td colspan="2">Python Software Foundation</td></tr>
<tr><td><a id="container-orchestrator"></a>Container orchestrator</td><td>Docker Swarm or Docker Compose, which provide the secrets under <code>/run/secrets</code></td><td colspan="2">Docker, Inc.</td></tr>
<tr><td><a id="image-registry"></a>Image registry</td><td>Docker Hub, where the image is published</td><td colspan="2">Docker, Inc.</td></tr>
<tr><td><a id="ci-service"></a>CI service</td><td>GitHub Actions, which runs the shared workflow</td><td colspan="2">GitHub, Inc.</td></tr>
</tbody>
</table>
