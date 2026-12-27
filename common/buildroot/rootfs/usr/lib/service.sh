# service.sh - start and stop a program in the background.
#
# A script in /etc/init.d sets NAME and COMMAND and ends with:
#   . /usr/lib/service.sh

PIDFILE="/var/run/${NAME}.pid"
LOGFILE="/var/log/${NAME}.log"

service_start() {
    printf "Starting %s: " "${NAME}"
    ${COMMAND} >> "${LOGFILE}" 2>&1 < /dev/null &
    echo $! > "${PIDFILE}"
    sleep 1
    if kill -0 "$(cat "${PIDFILE}")" 2>/dev/null; then
        echo "OK"
    else
        echo "FAILED (see ${LOGFILE})"
        rm -f "${PIDFILE}"
        return 1
    fi
}

service_stop() {
    printf "Stopping %s: " "${NAME}"
    if [ -f "${PIDFILE}" ]; then
        pid="$(cat "${PIDFILE}")"
        kill "${pid}" 2>/dev/null
        rm -f "${PIDFILE}"
        # Some programs need a moment, for example to end others that they have started.
        n=0
        while kill -0 "${pid}" 2>/dev/null && [ "$n" -lt 15 ]; do
            n=$((n + 1))
            sleep 1
        done
    fi
    echo "OK"
}

case "$1" in
    start)   service_start ;;
    stop)    service_stop ;;
    restart) service_stop; service_start ;;
    *)       echo "Usage: $0 {start|stop|restart}"; exit 1 ;;
esac
