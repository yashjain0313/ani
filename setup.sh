#!/usr/bin/env bash

set -euo pipefail

PROJECT_DIR=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

run_as_root() {
    if [[ $EUID -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

if [[ ! -f "$PROJECT_DIR/package.json" || ! -f "$PROJECT_DIR/package-lock.json" ]]; then
    fail "Run this script from a complete project clone containing package.json and package-lock.json."
fi

if [[ ! -r /etc/os-release ]]; then
    fail "Cannot identify this Linux distribution. This setup script supports Debian and Ubuntu."
fi

# shellcheck disable=SC1091
source /etc/os-release
case "${ID:-}" in
    debian|ubuntu) ;;
    *) fail "This setup script supports Debian and Ubuntu; detected '${ID:-unknown}'." ;;
esac

command -v apt-get >/dev/null 2>&1 || fail "apt-get is required."
if [[ $EUID -ne 0 ]]; then
    command -v sudo >/dev/null 2>&1 || fail "Install sudo or run this script as root."
    sudo -v
fi

printf 'Installing Node.js 20+, npm, Ansible, and setup tools...\n'
run_as_root apt-get update
run_as_root apt-get install -y ca-certificates curl gnupg

run_as_root install -d -m 0755 /etc/apt/keyrings
curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
    | run_as_root gpg --dearmor --yes -o /etc/apt/keyrings/nodesource.gpg
run_as_root chmod 0644 /etc/apt/keyrings/nodesource.gpg

architecture=$(dpkg --print-architecture)
printf 'deb [arch=%s signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_20.x nodistro main\n' "$architecture" \
    | run_as_root tee /etc/apt/sources.list.d/nodesource.list >/dev/null

run_as_root apt-get update
run_as_root apt-get install -y nodejs ansible openssl

command -v node >/dev/null 2>&1 || fail "Node.js installation did not provide the node command."
node -e 'if (Number(process.versions.node.split(".")[0]) < 20) process.exit(1)' \
    || fail "Node.js 20 or newer is required."
command -v npm >/dev/null 2>&1 || fail "npm was not installed."
command -v ansible-playbook >/dev/null 2>&1 || fail "Ansible was not installed."

if [[ -e "$PROJECT_DIR/.env" ]]; then
    printf '\nExisting .env found; leaving it unchanged.\n'
    printf 'Make sure it defines OPENAI_API_KEY and ADMIN_PASSWORD before starting the app.\n'
else
    printf '\nConfigure the app environment.\n'
    IFS= read -r -s -p 'OpenAI API key: ' openai_key
    printf '\n'
    [[ -n "$openai_key" ]] || fail "An OpenAI API key is required."

    read -r -p 'Admin username [admin]: ' admin_username
    admin_username=${admin_username:-admin}
    [[ "$admin_username" =~ ^[A-Za-z0-9_-]+$ ]] \
        || fail "Use only letters, numbers, underscores, and hyphens in the admin username."

    while true; do
        IFS= read -r -s -p 'Admin password (at least 12 characters): ' admin_password
        printf '\n'
        [[ ${#admin_password} -ge 12 ]] || {
            printf 'Password must be at least 12 characters.\n'
            continue
        }
        IFS= read -r -s -p 'Confirm admin password: ' admin_password_confirm
        printf '\n'
        [[ "$admin_password" == "$admin_password_confirm" ]] && break
        printf 'Passwords did not match. Try again.\n'
    done

    escape_env_value() {
        local value=$1
        value=${value//\\/\\\\}
        value=${value//\"/\\\"}
        printf '%s' "$value"
    }

    umask 077
    env_tmp=$(mktemp "$PROJECT_DIR/.env.XXXXXX")
    trap 'if [[ -n "${env_tmp:-}" ]]; then rm -f -- "$env_tmp"; fi' EXIT
    {
        printf 'OPENAI_API_KEY="%s"\n' "$(escape_env_value "$openai_key")"
        printf 'OPENAI_MODEL="gpt-4o-mini"\n'
        printf 'ADMIN_USERNAME="%s"\n' "$(escape_env_value "$admin_username")"
        printf 'ADMIN_PASSWORD="%s"\n' "$(escape_env_value "$admin_password")"
        printf 'JWT_SECRET="%s"\n' "$(openssl rand -hex 32)"
        printf 'SESSION_SECRET="%s"\n' "$(openssl rand -hex 32)"
    } > "$env_tmp"
    chmod 600 "$env_tmp"
    mv "$env_tmp" "$PROJECT_DIR/.env"
    env_tmp=
    unset openai_key admin_password admin_password_confirm
    printf 'Created .env with restrictive permissions.\n'
fi

printf '\nInstalling project dependencies...\n'
cd "$PROJECT_DIR"
npm ci

printf '\nSetup complete.\n'
printf 'Start the app with: npm start\n'
printf 'Then open: http://localhost:3000\n'
