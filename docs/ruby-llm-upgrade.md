# RubyLLM upgrade

The app pins RubyLLM `~> 2.2.0`. Application-owned `Chat` and `Message`
records remain in place; RubyLLM owns the model registry, tool calls, usage
ledger and supporting tables under `ruby_llm_*` names.

## Existing databases

Back up the primary database and stop application processes, including active
SSE requests, before migrating. Databases still on RubyLLM 1.x use the
upstream **rename** strategy first. Do not run old and new application
versions against the same database during the upgrade.

```bash
BUNDLE_FROZEN=true bundle install
bin/rails db:migrate
bin/rails ruby_llm:load_models
bin/rails zeitwerk:check
```

Run these commands with the deployed environment and database configuration
(e.g. `RAILS_ENV=production`). The model-loading task uses the packaged
registry and requires no provider network call. Restart the application only
after all commands succeed. Check a saved conversation and a streamed reply.
For Docker development, prefix each command with `docker compose run --rm web`.

The schema already had RubyLLM 1.16's required message/tool-call columns.
The checked-in migrations apply the 2.0 prepare, backfill and finish phases
before the 2.1 additions and the 2.2 FileStore and run-claim schema. They
preserve IDs, structured content, thinking signatures, tool-result links
and token counters. Usage rows retain the original provider and model.

The 2.0 migrations were rendered from the upstream PostgreSQL rename-mode
templates, retaining validation, concurrent indexes and resumable backfills.
Their small content-rendering helper is frozen under `db/migrate/support/`,
with upstream's MIT license, because RubyLLM 2.1 removes its 2.0 helpers.
Do not replace these historical migrations with calls to the installed gem's
upgrade generator. This allows both existing databases and fresh installs to
migrate while using the current RubyLLM dependency.

Legacy message columns and the backfill progress table remain for inspection;
cleanup can follow in a separate deployment after all environments are
verified. The migrations fail explicitly when legacy usage lacks an
identifiable model. Repair the affected model references before retrying;
do not invent provider/model identities or reset the database.

These migrations are forward-only. Rollback requires restoring the backup
and the previous application version together, rather than `db:rollback`.

## Behavior changes

Tools use `parameters`, and provider timing hooks the transport connection.
`ChatAgent` controls the `step` loop so valid choices persist their result
and end the turn without another model request. Invalid choices return an
error the model can recover from; ordinary tools continue to a model answer;
tools needing approval pause safely.
The earlier RubyLLM upgrade preserved the SSE contract. The subsequent
[AG-UI migration](adr/0002-ag-ui-assistant-ui.md) replaces those private event
shapes with typed AG-UI events and assistant-ui rendering.

The migration specs rehearse the complete historical migration chain in an
isolated PostgreSQL schema. Request/service specs mock only provider HTTP
responses and verify streaming, persistence, usage and choices resumption.

Upstream references: [2.0 guide](https://github.com/crmne/ruby_llm/blob/v2.0.0/docs/_reference/upgrading.md),
[2.1 guide](https://github.com/crmne/ruby_llm/blob/v2.1.1/docs/_reference/upgrading.md),
and [2.2 guide](https://rubyllm.com/upgrading/).
