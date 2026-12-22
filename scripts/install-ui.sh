#!/usr/bin/env bash
# UI policy only: never filter an interactive command or record its transcript.
# Individual maintenance commands and the manual installer keep detailed output.
run_install_step() {
  local managed=$1 base=$2 arg=$3 rc=0 output
  last_step=${arg#--}
  if [[ $managed == 1 ]]; then
    case "$arg" in
      --system-check)
        # Keep the provider/network warning and explicit validation errors.
        bash "$base/setup.sh" "$arg" 9>&- >/dev/null
        ;;
      --codex-status)
        # Not logged in is expected before the browser handoff.
        bash "$base/setup.sh" "$arg" 9>&- >/dev/null 2>&1
        ;;
      --github-status)
        # Keep the actionable token/permissions error, hide success metadata.
        bash "$base/setup.sh" "$arg" 9>&- >/dev/null
        ;;
      --system-apply|--security-check|--security-apply-key-verified|--runtime-apply|--rootless-apply|--github-apply|--github-connect|--methodology-apply|--hapi-local-apply|--hapi-defaults-check|--https-apply|--status)
        case "$arg" in
          --system-apply) echo 'Обновляем Ubuntu. Это может занять несколько минут.' ;;
          --runtime-apply) echo 'Устанавливаем инструменты разработки. Подождите.' ;;
          --rootless-apply) echo 'Настраиваем запуск приложений.' ;;
          --github-apply) echo 'Готовим подключение GitHub.' ;;
          --methodology-apply) echo 'Устанавливаем правила и навыки ИИ.' ;;
          --hapi-local-apply) echo 'Запускаем Business Studio.' ;;
          --https-apply) echo 'Настраиваем защищённый адрес. Это может занять несколько минут.' ;;
          --status) echo 'Проверяем, что всё работает.' ;;
        esac
        # Only audited pre-auth installation steps may expose a short failure
        # excerpt. No interactive or authenticated output is captured.
        case "$arg" in
          --system-apply|--runtime-apply|--rootless-apply|--github-apply)
            output=$(mktemp "${TMPDIR:-/run}/business-studio-step.XXXXXXXX") || return 1
            bash "$base/setup.sh" "$arg" 9>&- >"$output" 2>&1 || rc=$?
            if (( rc != 0 )); then
              printf '%s\n' 'Причина ошибки (для поддержки):' >&2
              tail -n 12 "$output" >&2
            fi
            rm -f -- "$output"
            return "$rc"
            ;;
          *) bash "$base/setup.sh" "$arg" 9>&- >/dev/null 2>&1 ;;
        esac
        ;;
      *)
        # Auth, device codes, Git identity questions and the final password
        # must stay on the real terminal, with no redirection or recording.
        bash "$base/setup.sh" "$arg" 9>&-
        ;;
    esac
  else
    case "$arg" in
      --system-apply|--runtime-apply|--rootless-apply|--github-apply)
        output=$(mktemp /run/business-studio-step.XXXXXXXX)
        printf '%s\n' 'Выполняется настройка; технический вывод будет показан при ошибке.'
        bash "$base/setup.sh" "$arg" 9>&- >"$output" 2>&1 || rc=$?
        if (( rc != 0 )); then tail -n 30 "$output" >&2; fi
        rm -f -- "$output"
        return "$rc"
        ;;
      *) bash "$base/setup.sh" "$arg" 9>&- ;;
    esac
  fi
}
