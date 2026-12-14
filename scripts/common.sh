# shellcheck shell=bash
die() { echo "$*" >&2; exit 1; }
valid_domain() {
    [[ ${#1} -le 253 && $1 =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$ ]]
}
home=/home/developer
# Shared by setup.sh and check.sh.
# shellcheck disable=SC2034
readonly state=/etc/business-studio
node=/opt/business-node/24.24.0
runtime() {
    uid=$(id -u developer)
    run=/run/user/$uid
    [[ $(getent passwd developer | cut -d: -f6) == "$home" && $uid -ge 1000 ]] || die 'Неверная учётная запись'
}
dev() {
    (cd / && runuser -u developer -- env -i HOME="$home" USER=developer LOGNAME=developer \
        LANG=C.UTF-8 PATH="$node/bin:$home/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
        XDG_RUNTIME_DIR="$run" DBUS_SESSION_BUS_ADDRESS="unix:path=$run/bus" "$@")
}
