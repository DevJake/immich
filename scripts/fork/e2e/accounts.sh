#!/usr/bin/env bash
set -euo pipefail

work="${E2E_WORK:?set E2E_WORK to a scratch directory}"
server="${E2E_SERVER:-http://127.0.0.1:2283}"

secret() {
  openssl rand -hex 16
}

admin_email="admin@e2e.invalid"
admin_password="$(secret)"
user_email="loui@e2e.invalid"
user_password="$(secret)"
replay_email="replay@e2e.invalid"
replay_password="$(secret)"
if [ -n "${GITHUB_ACTIONS:-}" ]; then
  for value in "$admin_password" "$user_password" "$replay_password"; do
    echo "::add-mask::$value"
  done
fi

api() {
  local method="$1" path="$2" body="$3" token="${4:-}"
  local args=(-fsS -X "$method" -H 'Content-Type: application/json' --data "$body")
  if [ -n "$token" ]; then
    args+=(-H "Authorization: Bearer $token")
  fi
  curl "${args[@]}" "$server/api$path"
}

api POST /auth/admin-sign-up "$(jq -n --arg e "$admin_email" --arg p "$admin_password" '{email:$e,password:$p,name:"E2E Admin"}')" >/dev/null
admin_token="$(api POST /auth/login "$(jq -n --arg e "$admin_email" --arg p "$admin_password" '{email:$e,password:$p}')" | jq -r .accessToken)"

for pair in "$user_email:$user_password:Loui" "$replay_email:$replay_password:Replay"; do
  IFS=: read -r email password name <<<"$pair"
  api POST /admin/users "$(jq -n --arg e "$email" --arg p "$password" --arg n "$name" '{email:$e,password:$p,name:$n,shouldChangePassword:false}')" "$admin_token" >/dev/null
done

umask 077
cat >"$work/accounts.env" <<EOF
E2E_SERVER=$server
E2E_ADMIN_EMAIL=$admin_email
E2E_ADMIN_PASSWORD=$admin_password
E2E_USER_EMAIL=$user_email
E2E_USER_PASSWORD=$user_password
E2E_REPLAY_EMAIL=$replay_email
E2E_REPLAY_PASSWORD=$replay_password
EOF
echo "Created the e2e admin, $user_email and $replay_email"
