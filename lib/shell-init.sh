# shellcheck shell=bash
# /usr/local/lib/gameserver/shell-init.sh
# Visar serverkommandona när ett interaktivt bash-skal startar. Källas (sourced) från
#   /etc/bash.bashrc                 interaktiva skal utan inloggning: "bash", pct enter
#   /etc/profile.d/zz-gameserver.sh  inloggningsskal: ssh, su -, konsol
# Debian/Ubuntu läser båda i ett inloggningsskal; spärren nedan gör att listan bara visas en gång
# per skal. Spärren exporteras inte, så ett nytt "bash" visar listan igen.
# Gör ingenting (och skriver ingenting) i skript, cron, "ssh host kommando" och "bash -c".
# Stäng av med GS_NO_BANNER=1.

# Bara bash
[ -n "${BASH_VERSION:-}" ] || return 0
# Bara interaktiva skal, inte "bash -c '...'" och inte om redan visad i det här skalet
case $- in
  *i*) ;;
  *) return 0 ;;
esac
[ -z "${BASH_EXECUTION_STRING:-}" ] || return 0
[ -z "${GS_BANNER_SHOWN:-}" ] || return 0
[ -z "${GS_NO_BANNER:-}" ] || return 0
GS_BANNER_SHOWN=1

# Kort ruta: ren text, ingen nätåtkomst och ingen docker, så att den visas direkt.
gs_banner() {
  # Lokalt: hostname -I och en markörfil, ingen nätåtkomst och ingen docker
  local IP
  IP=$(hostname -I 2>/dev/null | awk '{print $1}')
  echo
  echo "  Server commands (full list: gameserver-help)"
  echo "    IP:       ${IP:-<lxc-ip>}"
  if [ -f /opt/portainer-agent/enabled ]
  then
    echo "    Portainer agent: ${IP:-<lxc-ip>}:9001   (add in Portainer as an Agent environment)"
  fi
  echo "    Status:   gameserver-status   gameserver-serverlog   gameserver-versions"
  echo "    Control:  gameserver-start    gameserver-stop        gameserver-restart"
  echo "    Data:     gameserver-backup   gameserver-update"
  local PWN
  PWN=$(sed -n 's/^PASSWORD_FIELDS=//p' /etc/gameserver.conf 2>/dev/null | tail -n1 | tr -d '"' | tr ',' '\n' | sed 's/|.*//;s/^ *//;s/ *$//' | paste -sd, - | sed 's/,/, /g')
  if [ -n "$PWN" ]
  then
    echo "    Passwords: password  (show or change: $PWN)"
  else
    echo "    Passwords: password  (show or change)"
  fi
  echo "    AI:       gameserver-mcp      (connect Claude or another AI, 3 steps)"
  if [ -f /usr/bin/update ] && grep -qi 'community-scripts' /usr/bin/update 2>/dev/null
  then
    echo "    Helper:   update              (Proxmox community-scripts)"
  fi
  echo
}
gs_banner
unset -f gs_banner
