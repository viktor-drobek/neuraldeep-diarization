# Testing

This old-family skill uses a POSIX shell client (`scripts/client.sh`) and has no
Python runtime dependency. The offline test is `tests/test_client.sh`; it checks
shell syntax, dependency guards, fail-closed billed-run behavior, and local
artifacts without contacting NeuralDeep.

The test deliberately does not load `.env`, does not read credentials, and does
not call a live or billed endpoint. `run` requires an explicit wallet limit and
`NEURALDEEP_CONFIRM_BILLED=1`; those controls were not exercised against a
provider in this change.
