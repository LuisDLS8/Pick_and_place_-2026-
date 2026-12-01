#!/bin/sh
# ts_agente.sh - Agente de la Raspberry Pi para la comunicacion bidireccional (PRUEBA MANUAL por SSH, sin systemd).
# Espera solicitudes de captura en el canal de control de ThingSpeak y ejecuta el ELF existente UNA vez por solicitud.
# Uso:  sh ts_agente.sh [ruta_del_elf]       (por omision ~/MATLAB_ws/R2026a/prueba_thingspeak_pi.elf)
# Archivos en ~/.thingspeak/ (fuera de Git; clave/ids nunca se imprimen):
#   control_channel_id, control_read_key   (canal de control: ID numerico y Read API key)
#   write_key                              (la usa ts_send.sh para el canal de resultados)
#   ultima_solicitud (persistente), solicitud_actual, ultimo_resultado (los escribe/borra el agente y ts_send.sh)
#   PARAR (si existe, no se aceptan nuevas capturas), agente.lock (flock: una sola instancia)
# Reglas: al iniciar NO se ejecutan solicitudes que ya estaban en el canal; el id de la solicitud se guarda ANTES de
# lanzar el ELF y NUNCA se repite; el exito se comprueba por entry_id y correspondencia con idSolicitud (no por el
# codigo de salida del ELF, que es 1); cualquier error detiene el agente y requiere intervencion del operador.
# Parada: "touch ~/.thingspeak/PARAR" o comando 0 en el canal. NO es un paro de emergencia fisico del robot.
DIR="$HOME/.thingspeak"
ELF="${1:-$HOME/MATLAB_ws/R2026a/prueba_thingspeak_pi.elf}"
POLL="${TS_POLL:-5}"      # s entre lecturas (TS_POLL solo para pruebas)
EDAD_MAX=30               # s: antiguedad maxima (created_at del servidor) de una solicitud
FALLOS_MAX=5              # lecturas fallidas seguidas antes de detenerse
T_ELF=60                  # s maximos de ejecucion del ELF

log()    { echo "[$(date +%H:%M:%S)] $*"; }
error()  { log "ERROR: $1. Agente detenido: se requiere intervencion del operador."; exit 1; }
atomico() { printf '%s\n' "$2" > "$1.tmp" && mv "$1.tmp" "$1"; }
jget()   { printf '%s' "$1" | sed -n 's/.*"'"$2"'": *"\{0,1\}\([^",}]*\).*/\1/p'; }
leer_ultima() {   # JSON del ultimo registro del canal de control (la clave va por stdin, no en la lista de procesos)
  printf 'url = "https://api.thingspeak.com/channels/%s/feeds/last.json?api_key=%s"\n' "$CH" "$KEY" \
    | curl -sS --max-time 15 --config - 2>/dev/null
}

canal_vacio() {   # 0 solo si el canal es accesible con la clave Y no tiene publicaciones (last.json devuelve -1 en ambos casos: vacio y sin acceso)
  R=$(printf 'url = "https://api.thingspeak.com/channels/%s/feeds.json?results=1&api_key=%s"\n' "$CH" "$KEY" \
    | curl -sS --max-time 15 --config - 2>/dev/null) || return 1
  R=$(printf '%s' "$R" | tr -d ' \r\n')
  case "$R" in *'"channel":{'*'"feeds":[]'*) return 0;; esac
  return 1
}

for c in curl flock timeout date; do command -v "$c" >/dev/null 2>&1 || { echo "falta el comando $c"; exit 1; }; done
[ -x "$ELF" ] || error "no existe o no es ejecutable el ELF: $ELF"
CH=$(tr -d ' \r\n' < "$DIR/control_channel_id" 2>/dev/null)
KEY=$(tr -d ' \r\n' < "$DIR/control_read_key" 2>/dev/null)
case "$CH" in ''|*[!0-9]*) error "control_channel_id ausente o invalido";; esac
[ "${#KEY}" -eq 16 ] || error "control_read_key ausente o no tiene 16 caracteres"

exec 9>"$DIR/agente.lock"
flock -n 9 || { echo "Ya hay otra instancia del agente en ejecucion."; exit 1; }
trap 'rm -f "$DIR/solicitud_actual"; log "Agente interrumpido."; exit 0' INT TERM
# Estado de una ejecucion anterior (p. ej. agente matado en pleno ciclo): no puede confundirse con una solicitud nueva
rm -f "$DIR/solicitud_actual" "$DIR/ultimo_resultado"

# Base: lo que ya existe en el canal NO se ejecuta
ULT_ID=$(cat "$DIR/ultima_solicitud" 2>/dev/null)
case "$ULT_ID" in ''|*[!0-9]*) ULT_ID=0;; esac
JS=$(leer_ultima) || error "no se pudo leer el canal de control al iniciar (Internet, ID o clave)"
VISTO=$(jget "$JS" entry_id)
if [ -z "$VISTO" ]; then
  if [ "$(printf '%s' "$JS" | tr -d ' \r\n')" = "-1" ] && canal_vacio; then VISTO=0
  else error "canal de control sin acceso o respuesta inesperada al iniciar (clave, ID o Internet)"; fi
else
  B=$(jget "$JS" field1)
  case "$B" in ''|*[!0-9]*) ;; *) [ "$B" -gt "$ULT_ID" ] && ULT_ID=$B ;; esac
fi
atomico "$DIR/ultima_solicitud" "$ULT_ID"
log "Agente listo. ELF: $ELF | entry_id base: $VISTO | ultima solicitud: $ULT_ID | esperando solicitud NUEVA."

ejecutar() {   # $1 = idSolicitud
  ULT_ID=$1
  atomico "$DIR/ultima_solicitud" "$1"      # ANTES del ELF: esta solicitud no se repite aunque falle
  rm -f "$DIR/ultimo_resultado"
  atomico "$DIR/solicitud_actual" "$1"
  timeout "$T_ELF" "$ELF"                    # su codigo de salida (1) no se usa
  rm -f "$DIR/solicitud_actual"
  RES=$(cat "$DIR/ultimo_resultado" 2>/dev/null)
  set -- $RES
  if [ "$1" = "OK" ] && [ "$4" = "$ULT_ID" ] && [ "${2:-0}" -gt 0 ]; then
    log "Solicitud $ULT_ID: publicacion confirmada (entry_id $2). Sin repetir."
  else
    error "publicacion no confirmada para la solicitud $ULT_ID (resultado: ${RES:-ausente}); no se repite automaticamente"
  fi
}

procesar() {   # $1 = JSON del registro nuevo
  ID=$(jget "$1" field1); CMD=$(jget "$1" field2); CRE=$(jget "$1" created_at)
  case "$ID" in ''|*[!0-9]*) log "RECHAZADA (entry_id $EID): idSolicitud invalido"; return;; esac
  case "$CMD" in
    0) log "Comando 0 recibido: se detienen las nuevas capturas."; exit 0;;
    1) ;;
    *) log "RECHAZADA (id $ID): comando invalido"; return;;
  esac
  AHORA=$(date +%s); CRE_S=$(date -u -d "$CRE" +%s 2>/dev/null)
  [ -n "$CRE_S" ] || { log "RECHAZADA (id $ID): created_at ilegible"; return; }
  EDAD=$((AHORA - CRE_S)); DIF=$((CRE_S - ID))
  if   [ "$ID" -le "$ULT_ID" ];                         then log "RECHAZADA (id $ID): duplicada o antigua (ultima $ULT_ID)"
  elif [ "$ID" -gt $((AHORA + 5)) ];                    then log "RECHAZADA (id $ID): id en el futuro"
  elif [ "$EDAD" -gt "$EDAD_MAX" ] || [ "$EDAD" -lt -5 ]; then log "RECHAZADA (id $ID): vencida (edad $EDAD s)"
  elif [ "$DIF" -gt 30 ] || [ "$DIF" -lt -5 ];           then log "RECHAZADA (id $ID): id incoherente con la hora del servidor ($DIF s)"
  else
    log "Solicitud $ID aceptada (entry_id $EID, edad $EDAD s)."
    ejecutar "$ID"
  fi
}

FALLOS=0
while :; do
  [ -e "$DIR/PARAR" ] && { log "PARAR detectado: no se aceptan nuevas capturas."; exit 0; }
  JS=$(leer_ultima); rc=$?
  EID=$(jget "$JS" entry_id)
  case "$EID" in ''|*[!0-9]*) EID="";; esac
  if [ "$rc" -eq 0 ] && [ -z "$EID" ] && [ "$(printf '%s' "$JS" | tr -d ' \r\n')" = "-1" ] && canal_vacio; then
    FALLOS=0   # respuesta valida: canal accesible, aun sin publicaciones; no es un error de comunicacion
  elif [ "$rc" -ne 0 ] || [ -z "$EID" ]; then
    FALLOS=$((FALLOS + 1)); log "Lectura del canal fallida ($FALLOS/$FALLOS_MAX)"
    [ "$FALLOS" -ge "$FALLOS_MAX" ] && error "sin comunicacion con ThingSpeak"
  else
    FALLOS=0
    if [ "$EID" -gt "$VISTO" ]; then VISTO=$EID; procesar "$JS"; fi
  fi
  sleep "$POLL"
done
