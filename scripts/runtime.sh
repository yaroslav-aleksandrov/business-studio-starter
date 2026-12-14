#!/usr/bin/env bash
# Stage 3: install pinned runtime and agent packages; no service or login yet.
set -Eeuo pipefail
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
umask 077
export LC_ALL=C
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $# == 0 ]] || die 'Этот этап не принимает аргументы.'
[[ $EUID == 0 ]] || die 'Запустите от root.'
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && $(uname -m) == x86_64 ]] || die 'Нужна Ubuntu 24.04 x86-64.'
[[ ! -e /run/reboot-required ]] || die 'Сначала выполните плановую перезагрузку.'
[[ -f /var/lib/business-studio/developer-created ]] || die 'Сначала выполните этап безопасности.'
[[ $(id -Gn developer) == developer && $(id -u developer) != 0 ]] || die 'Неожиданные права developer.'
home=/home/developer
[[ -d $home/projects && $(stat -c %u "$home") == "$(id -u developer)" ]] || die 'Рабочая среда developer не подготовлена.'
# Do not install or replace agent software while a HAPI service is in use.
if pgrep -u developer -f '(^|/)(hapi|codex)( |$|/)' >/dev/null; then
  die 'Обнаружены процессы агента. Установка не выполняется во время работы.'
fi
node_version=24.24.0
codex_version=0.177.3
hapi_version=0.37.3
# Published SHA256 from https://nodejs.org/en/blog/release/v24.24.0
node_sha=e18f625c59096773a08eabc889e41a9b44a265478ca3ad36441b66f8216dde17
node_root=/opt/business-node
node_dir="$node_root/$node_version"
prefix="$home/.local"
runtime_path="$node_dir/bin:$prefix/bin:/usr/bin:/bin"
registry=https://registry.npmjs.org
printf 'Node.js %s; Codex %s; HAPI %s\n' "$node_version" "$codex_version" "$hapi_version"
export DEBIAN_FRONTEND=noninteractive
apt-get -o DPkg::Lock::Timeout=300 -o APT::Update::Error-Mode=any update
apt-get -o DPkg::Lock::Timeout=300 -y --no-remove install ca-certificates curl git xz-utils bubblewrap ripgrep python3
[[ ! -L $node_root ]] || die 'Неожиданная ссылка в каталоге Node.js.'
install -d -o root -g root -m 755 "$node_root"
tmp=$(mktemp -d "$node_root/.install.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
if [[ ! -e $node_dir && ! -L $node_dir ]]; then
  archive="node-v$node_version-linux-x64.tar.xz"
  curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 20 --max-time 300 \
    "https://nodejs.org/dist/v$node_version/$archive" -o "$tmp/$archive"
  (cd "$tmp"; printf '%s  %s\n' "$node_sha" "$archive" | sha256sum -c -)
  mkdir "$tmp/node"
  tar --extract --xz --file="$tmp/$archive" --directory="$tmp/node" --strip-components=1 --no-same-owner --no-same-permissions
  chmod -R a+rX,go-w "$tmp/node"
  chown -R root:root "$tmp/node"
  printf '%s\n' "$node_sha" > "$tmp/node/.business-studio-sha256"
  mv -T "$tmp/node" "$node_dir"
fi
[[ -d $node_dir && ! -L $node_dir && $(stat -c %u "$node_dir") == 0 ]] || die 'Неожиданное состояние Node.js.'
[[ -f $node_dir/.business-studio-sha256 && $(cat "$node_dir/.business-studio-sha256") == "$node_sha" ]] || die 'Неизвестная установка Node.js; не перезаписываем.'
as_developer() {
  runuser -u developer -- env -i HOME="$home" USER=developer LOGNAME=developer PATH="$runtime_path" LANG=C.UTF-8 "$@"
}
cd /
[[ $(as_developer "$node_dir/bin/node" --version) == "v$node_version" ]] || die 'Версия Node.js не совпадает.'
as_developer mkdir -p "$prefix"
as_developer "$node_dir/bin/npm" --version
# Resolve the exact versions in the official registry, not a floating latest tag.
for spec in "@openai/codex@$codex_version" "@twsxtd/hapi@$hapi_version"; do
  expected=${spec##*@}
  actual=$(as_developer "$node_dir/bin/npm" view "$spec" version --registry="$registry" --fetch-retries=2)
  [[ $actual == "$expected" ]] || die "Версия пакета недоступна: $spec"
done
package_version() {
  as_developer "$node_dir/bin/node" -e 'const fs=require("node:fs");const p=process.argv[1];if(fs.existsSync(p)) process.stdout.write(JSON.parse(fs.readFileSync(p,"utf8")).version)' "$prefix/lib/node_modules/$1/package.json"
}
for spec in "@openai/codex@$codex_version" "@twsxtd/hapi@$hapi_version"; do
  package=${spec%@*}
  expected=${spec##*@}
  installed=$(package_version "$package")
  [[ -z $installed || $installed == "$expected" ]] || die "Уже установлена другая версия $package; обновление требует отдельной процедуры."
done
# npm scripts and native package initialization always run without root privileges.
as_developer "$node_dir/bin/npm" install --global --prefix "$prefix" --registry="$registry" --no-audit --no-fund \
  "@openai/codex@$codex_version" "@twsxtd/hapi@$hapi_version"
[[ $(package_version @openai/codex) == "$codex_version" ]] || die 'Неверная версия пакета Codex.'
[[ $(package_version @twsxtd/hapi) == "$hapi_version" ]] || die 'Неверная версия пакета HAPI.'
printf '\n=== Versions (developer) ===\n'
as_developer node --version
as_developer npm --version
as_developer git --version
as_developer bwrap --version
cv=$(as_developer codex --version)
hv=$(as_developer hapi --version)
printf '%s\n%s\n' "$cv" "$hv"
[[ $cv == *"$codex_version"* && $hv == *"$hapi_version"* ]] || die 'Версия запущенного CLI отличается от ожидаемой.'
bash "$script_dir/sandbox.sh"
printf '\n%s\n' 'Среда установлена. Службы HAPI не запущены, порты не открыты, вход в Codex ещё предстоит.'
