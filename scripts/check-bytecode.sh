#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXPECTED_HUFFC_VERSION="0.3.2"
SOURCE="${ROOT}/JumpiProtocol.huff"
ARTIFACT="${ROOT}/bytecode.txt"

if ! command -v huffc >/dev/null 2>&1; then
  echo "error: huffc not found; see BUILD.md for the pinned installation" >&2
  exit 127
fi

VERSION="$(huffc --version 2>&1)"
if [[ "${VERSION}" != *"${EXPECTED_HUFFC_VERSION}"* ]]; then
  echo "error: expected Huff compiler ${EXPECTED_HUFFC_VERSION}, got: ${VERSION}" >&2
  exit 1
fi

if [[ ! -f "${ARTIFACT}" ]]; then
  echo "error: checked-in deployment artifact missing: ${ARTIFACT}" >&2
  exit 1
fi

TMP="$(mktemp)"
trap 'rm -f "${TMP}"' EXIT

# huffc writes the complete deployment bytecode to stdout with --bytecode.
huffc --bytecode --evm-version shanghai "${SOURCE}" > "${TMP}"

EXPECTED="$(tr -d '[:space:]' < "${ARTIFACT}" | tr '[:upper:]' '[:lower:]')"
ACTUAL="$(tr -d '[:space:]' < "${TMP}" | tr '[:upper:]' '[:lower:]')"

if [[ -z "${EXPECTED}" ]] || [[ ! "${EXPECTED}" =~ ^[0-9a-f]+$ ]] || (( ${#EXPECTED} % 2 != 0 )); then
  echo "error: bytecode.txt is not an even-length hexadecimal byte string" >&2
  exit 1
fi

if [[ -z "${ACTUAL}" ]] || [[ ! "${ACTUAL}" =~ ^[0-9a-f]+$ ]] || (( ${#ACTUAL} % 2 != 0 )); then
  echo "error: compiler output is not an even-length hexadecimal byte string" >&2
  exit 1
fi

if [[ "${EXPECTED}" != "${ACTUAL}" ]]; then
  echo "error: source compilation does not match bytecode.txt" >&2
  echo "expected bytes: $(( ${#EXPECTED} / 2 )); compiled bytes: $(( ${#ACTUAL} / 2 ))" >&2
  diff -u <(printf '%s\n' "${EXPECTED}") <(printf '%s\n' "${ACTUAL}") || true
  exit 1
fi

echo "OK: huffc ${EXPECTED_HUFFC_VERSION} / Shanghai source bytecode matches bytecode.txt ($(( ${#ACTUAL} / 2 )) bytes)"
