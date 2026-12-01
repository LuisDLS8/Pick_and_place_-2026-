#!/bin/sh
# ts_send.sh - Publica UNA actualizacion en ThingSpeak (HTTP POST, 8 campos) desde la Raspberry Pi.
# Uso:  sh ts_send.sh clase Xp Yp Ap Xh Yh Ah [idCiclo]    ("nan" o "-" omite ese campo)
# F1 idCiclo: si se da el 8o argumento (hora UNIX del fin de la captura, <= 300 s de antiguedad) se usa ese;
# si no, hora UNIX (date +%s) al iniciar. Los reintentos conservan el mismo idCiclo.
# Clave: $HOME/.thingspeak/write_key (una linea, 16 caracteres, chmod 600). Nunca se imprime ni se sube a Git.
# Solicitud activa (bidireccional): si existe $HOME/.thingspeak/solicitud_actual (lo crea ts_agente.sh) se envia
# status=RQ=<idSolicitud> junto con los campos y se escribe (atomico) $HOME/.thingspeak/ultimo_resultado
# ("OK <entry_id> <idCiclo> <RQ>" o "FALLO <codigo> <RQ>"). Si no existe, funciona como antes (sin status).
# Una solicitud con mas de 40 s de antiguedad NO se publica (codigo 7).
# Salida: "entry_id=<N> idCiclo=<ID>" solo si ThingSpeak devolvio entry_id > 0.
# Codigos de salida: 0 ok | 2 argumentos | 3 clave | 4 reloj sin sincronizar o idCiclo fuera de rango | 5 red/curl | 6 ThingSpeak rechazo (entry_id 0) | 7 solicitud vencida
DIR="$HOME/.thingspeak"
KEYFILE="$DIR/write_key"
LASTFILE="$DIR/last_publish"
URL="https://api.thingspeak.com/update.json"
RQFILE="$DIR/solicitud_actual"
RESFILE="$DIR/ultimo_resultado"
MIN_INT="${TS_MIN_INT:-16}"   # s entre publicaciones (limite gratuito: 15 s por canal); TS_MIN_INT solo para pruebas
MAX_TRY=3      # intentos maximos
VIG_RQ=40      # s maximos entre la solicitud y su publicacion
RQ=""

# Fin con codigo; si hay solicitud activa deja el resultado (escritura atomica)
salir() {
  if [ -n "$RQ" ]; then
    printf '%s\n' "FALLO $1 $RQ" > "$RESFILE.tmp" && mv "$RESFILE.tmp" "$RESFILE"
  fi
  exit "$1"
}

[ $# -eq 7 ] || [ $# -eq 8 ] || { echo "ts_send: se esperan 7 u 8 argumentos"; exit 2; }
for v in "$@"; do
  case "$v" in
    nan|-nan|NaN|NAN|-) ;;
    *) printf '%s' "$v" | grep -Eq '^-?[0-9]+(\.[0-9]+)?$' || { echo "ts_send: argumento no numerico"; exit 2; } ;;
  esac
done

[ -r "$KEYFILE" ] || { echo "ts_send: falta el archivo de clave"; exit 3; }
KEY=$(tr -d ' \r\n' < "$KEYFILE")
[ "${#KEY}" -eq 16 ] || { echo "ts_send: la clave debe tener 16 caracteres"; exit 3; }

if [ -r "$RQFILE" ]; then
  RQ=$(tr -d ' \r\n' < "$RQFILE")
  case "$RQ" in ''|*[!0-9]*) echo "ts_send: solicitud_actual invalida"; exit 2 ;; esac
fi

AHORA=$(date +%s)
if [ $# -eq 8 ]; then
  ID="$8"
  case "$ID" in ''|*[!0-9]*) echo "ts_send: idCiclo invalido"; exit 2 ;; esac
  set -- "$1" "$2" "$3" "$4" "$5" "$6" "$7"
else
  ID=$AHORA
fi
if [ "$AHORA" -le 1700000000 ] || [ "$ID" -le 1700000000 ] || [ "$ID" -gt $((AHORA + 5)) ] || [ $((AHORA - ID)) -gt 300 ]; then
  echo "ts_send: reloj sin sincronizar o idCiclo fuera de rango"; salir 4
fi

BODY="api_key=$KEY&field1=$ID"
if [ -n "$RQ" ]; then BODY="$BODY&status=RQ%3D$RQ"; fi
n=2
for v in "$@"; do
  case "$v" in
    nan|-nan|NaN|NAN|-) ;;
    *) BODY="$BODY&field$n=$v" ;;
  esac
  n=$((n+1))
done

intento=1
codigo=5
while [ "$intento" -le "$MAX_TRY" ]; do
  # Respetar el intervalo minimo desde la ultima publicacion
  if [ -r "$LASTFILE" ]; then
    ult=$(cat "$LASTFILE"); ahora=$(date +%s); falta=$((MIN_INT - (ahora - ult)))
    if [ "$falta" -gt 0 ] && [ "$falta" -le "$MIN_INT" ]; then sleep "$falta"; fi
  fi
  if [ -n "$RQ" ] && [ $(( $(date +%s) - RQ )) -gt "$VIG_RQ" ]; then
    echo "ts_send: solicitud vencida; no se publica"; salir 7
  fi
  RESP=$(printf '%s' "$BODY" | curl -sS --max-time 20 --data @- "$URL" 2>/dev/null)
  rc=$?
  date +%s > "$LASTFILE"
  if [ "$rc" -ne 0 ]; then
    codigo=5
  else
    EID=$(printf '%s' "$RESP" | sed -n 's/.*"entry_id": *\([0-9][0-9]*\).*/\1/p')
    if [ -n "$EID" ] && [ "$EID" -gt 0 ]; then
      echo "entry_id=$EID idCiclo=$ID"
      if [ -n "$RQ" ]; then
        printf '%s\n' "OK $EID $ID $RQ" > "$RESFILE.tmp" && mv "$RESFILE.tmp" "$RESFILE"
      fi
      exit 0
    fi
    codigo=6
  fi
  echo "ts_send: intento $intento/$MAX_TRY fallido (codigo $codigo)"
  intento=$((intento+1))
done
salir "$codigo"
