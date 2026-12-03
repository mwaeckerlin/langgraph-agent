- 2026-12-03 **1.1.8**
    - Tests preserve foreign or unlabelled containers, idle volumes and networks, and report failed resource discovery and cleanup. Checkout locks and private build tags cover the complete test lifecycle.
    - Image checks clean up interrupted probes and distinguish missing interpreters from Docker or execution failures. The no-database check requires a successfully observed exit status and error message.
    - The guide explains persistent deployment data, test cleanup and the existing database and model-key precedence rules.
    - Tests: `npm run test:audit` checks the requirements and every Python package of the built image with pip-audit and keeps both reports.
    - Tests: a second interruption no longer stops the removal of the test containers and images, and another test run of the same checkout is refused until that removal has ended.

- 2026-12-01 **1.1.7**
    - A push never cancels a run that a person started by hand

- 2026-12-01 **1.1.6**
    - A push cancels the running pipeline of an earlier commit of the same branch

- 2026-12-01 **1.1.5**
    - The test documentation explains isolated runtime ownership, cleanup and the persistence check across an application restart.

- 2026-12-01 **1.1.4**
    - Every run of the end-to-end tests has its own compose project and image tags, and its containers carry the label of the machine queue that started them

- 2026-12-01 **1.1.3**
    - The README separates API use, n8n workflows, administration and graph development, and explains which settings take precedence over Docker secrets.

- 2026-11-30 **1.1.2**
    - The README links to LangGraph, LiteLLM and the base images again, names the port the sample stack publishes for the interactive API documentation, and its commands can be copied as they stand, without a `$ ` prompt

- 2026-09-26 **1.1.1**
    - The image is published for amd64 and arm64 under one tag, built and published automatically on every change and every week
    - The documentation states that the API is open to everybody when no API key is configured
    - Threads keep their state: a run on a thread did not write it to the database, so `GET /threads/{id}/state` always answered «Thread not found», and where a state existed it answered with an empty object
    - Several instances can start at the same moment against one database; before, all but one died while creating the checkpoint tables
    - The service starts again without an LLM key: the sample graph failed at start with «Missing credentials», so the documented local answer `[local-echo] …` never worked

- 2026-07-16 **1.1.0**
    - The shipped image is now automatically verified to contain no shell and no scripting language besides Python

- 2026-03-27 **1.0.0**
    - LangGraph agent workflows as a REST API: health check, list of graphs, stateless runs, threads with runs and state
    - Graphs are loaded from Python modules in a mounted directory
    - Threads are kept in PostgreSQL; the service refuses to start without a database
    - Bearer token authentication, with the key from a Docker secret or the environment
    - Any OpenAI compatible LLM endpoint; without a key the sample graph answers locally
