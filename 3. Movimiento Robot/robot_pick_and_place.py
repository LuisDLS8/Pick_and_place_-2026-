import argparse
import math
import os
import sys
import time

# Configuración del robot y parámetros calibrados
IP = "172.23.254.164"
HOME = [102.895866, 0.864012, 115.185326, 179.92714, 0.003037, 0.116368]  # Pose inicial [x, y, z, r, p, y]
Z_APROX, Z_AGARRE, Z_LIBERACION = 115.185326, 10.2, 33.3  # Alturas Z de seguridad, agarre y colocación (mm)
ROLL, PITCH, YAW_AGARRE = 180.0, 0.0, 0.1  # Orientación base de la herramienta
VEL_TRASLADO, VEL_VERTICAL = 80, 30  # Velocidades en traslados horizontales y movimientos en Z
TOL_POS, TOL_ANG = 2.0, 2.0  # Tolerancia para confirmar pose (mm y grados)
T_GRIPPER = 1.5  # Pausa tras abrir o cerrar la pinza (s)

# Zona permitida, simetría por clase y bloqueos de seguridad
POLIGONO = [(193.6, -229.7), (190.4, 202.9), (366.3, 203.5), (369.6, -224.6)]  # Área válida (X, Y)
PERIODO = {1: 0, 2: 120, 3: 90, 4: 72, 5: 60, 6: 90, 7: 60}  # Ángulo de simetría por clase (0 = sin giro)
LIMITES_TRABAJO = (102.895866, 369.6, -229.7, 203.5, 10.2, 115.185326)  # Caja límite (xmin, xmax, ymin, ymax, zmin, zmax)
TRAYECTORIAS_AUTORIZADAS = True  # Habilita ejecución automática tras validar rutas
SIGNO = 1  # Sentido de giro (+1 o -1)
SIGNO_CONFIRMADO = True  # Confirma sentido de giro validado físicamente
ARCHIVO_ID = os.path.join(os.path.expanduser("~"), ".pick_place", "ultimo_idciclo_robot.txt")  # Registro del último ciclo


class Cancelado(Exception):
    pass  # Interrupción manual del usuario (Ctrl+C)


def dentro(x, y):
    pos = neg = False  # Revisa si (x, y) queda del mismo lado en los 4 bordes
    for i in range(4):
        x1, y1 = POLIGONO[i]
        x2, y2 = POLIGONO[(i + 1) % 4]
        cruz = (x2 - x1) * (y - y1) - (y2 - y1) * (x - x1)
        pos |= cruz > 0
        neg |= cruz < 0
    return not (pos and neg)


def validar(d, a):
    errores = []
    clase, xp, yp, ap, xh, yh, ah = d  # Datos enviados por MATLAB

    if clase not in PERIODO:
        return ["clase invalida (debe ser 1..7; con SIN_PAR no hay movimiento)"]

    for nombre, valor in [("Xp", xp), ("Yp", yp), ("Xh", xh), ("Yh", yh)]:
        if not math.isfinite(valor):  # Rechaza NaN o infinito
            errores.append(f"{nombre} no es finito")

    for nombre, angulo in [("Ap", ap), ("Ah", ah)]:
        if clase == 1 and math.isnan(angulo):  # Clase 1 sin simetría angular permite NaN
            continue
        if not math.isfinite(angulo):
            errores.append(f"{nombre} no es finito")

    for nombre, x, y in [("pieza", xp, yp), ("hueco", xh, yh)]:
        if math.isfinite(x) and math.isfinite(y) and not dentro(x, y):  # Verifica zona calibrada
            errores.append(f"{nombre} fuera de la region calibrada")

    if a.id_ciclo is None or not math.isfinite(a.id_ciclo):
        errores.append("falta --id-ciclo")
    else:
        edad = time.time() - a.id_ciclo
        if edad > a.edad_max or edad < -3:  # Valida vigencia temporal de la captura
            errores.append(f"captura vencida o reloj incoherente (edad {edad:.0f} s)")
        if os.path.isfile(ARCHIVO_ID):
            with open(ARCHIVO_ID) as archivo:
                ultimo = float(archivo.read().strip() or 0)
            if a.id_ciclo <= ultimo:  # Evita repetir un ciclo ya ejecutado
                errores.append("idCiclo duplicado o anterior al ultimo ejecutado")
    return errores


def limites_validos():
    L = LIMITES_TRABAJO
    if L is None:
        return
    if len(L) != 6:
        raise RuntimeError("Se requieren seis limites de trabajo")
    for valor in L:
        if not isinstance(valor, (int, float)) or not math.isfinite(valor):
            raise RuntimeError("Limite de trabajo invalido")
    xmin, xmax, ymin, ymax, zmin, zmax = L
    if xmin >= xmax or ymin >= ymax or zmin >= zmax:
        raise RuntimeError("Los limites minimos deben ser menores a los maximos")


def fuera_de_limites(pose):
    xmin, xmax, ymin, ymax, zmin, zmax = LIMITES_TRABAJO
    x, y, z = pose[:3]  # Revisa solo posición cartesiana XYZ
    return not (xmin <= x <= xmax and ymin <= y <= ymax and zmin <= z <= zmax)


def giro_relativo(clase, Ap, Ah):
    p = PERIODO[clase]
    if p == 0 or math.isnan(Ap) or math.isnan(Ah):
        return 0.0
    diferencia = Ah - Ap
    return (diferencia + p / 2) % p - p / 2  # Menor giro equivalente según simetría


def yaw_norm(y):
    return (y + 180) % 360 - 180  # Normaliza ángulo a [-180°, 180°]


def trayectoria(d, signo):
    clase, xp, yp, ap, xh, yh, ah = d
    giro = giro_relativo(int(clase), ap, ah)
    yl = yaw_norm(YAW_AGARRE + signo * giro)  # Yaw final al liberar pieza

    def p(x, y, z, yaw):
        return [x, y, z, ROLL, PITCH, yaw]

    yp += 5  # Ajuste mecánico/calibración de +5 mm en Y
    yh += 5

    pasos = [  # Secuencia completa de Pick and Place (11 pasos)
        ("Abrir pinza", None, None, "abrir"),
        ("Ir sobre la pieza (Z_APROX)", p(xp, yp, Z_APROX, YAW_AGARRE), VEL_TRASLADO, None),
        ("Descender a Z_AGARRE", p(xp, yp, Z_AGARRE, YAW_AGARRE), VEL_VERTICAL, None),
        ("Cerrar pinza (agarre)", None, None, "cerrar"),
        ("Ascender a Z_APROX con la pieza", p(xp, yp, Z_APROX, YAW_AGARRE), VEL_VERTICAL, None),
        ("Girar a Yaw de liberacion (pieza elevada)", p(xp, yp, Z_APROX, yl), VEL_VERTICAL, None),
        ("Ir sobre el hueco (Z_APROX)", p(xh, yh, Z_APROX, yl), VEL_TRASLADO, None),
        ("Descender a Z_LIBERACION", p(xh, yh, Z_LIBERACION, yl), VEL_VERTICAL, None),
        ("Abrir pinza (liberar)", None, None, "abrir"),
        ("Ascender a Z_APROX", p(xh, yh, Z_APROX, yl), VEL_VERTICAL, None),
        ("Regresar a HOME", list(HOME), VEL_TRASLADO, None),
    ]
    return giro, yl, pasos


def en_pose(pos, pose):
    for i in range(3):  # Compara X, Y, Z
        if not abs(pos[i] - pose[i]) <= TOL_POS:
            return False
    for i in range(3, 6):  # Compara Roll, Pitch, Yaw con wrap-around
        if not abs(yaw_norm(pos[i] - pose[i])) <= TOL_ANG:
            return False
    return True


def revisar(arm, que):
    c, ew = arm.get_err_warn_code()  # Consulta códigos de error/advertencia del SDK
    if c != 0 or ew[0] != 0 or ew[1] != 0:
        raise RuntimeError(f"{que}: SDK code={c} error={ew[0]} advertencia={ew[1]}")
    if arm.state in (3, 4):  # Estado 3/4: pausa o paro
        raise RuntimeError(f"{que}: robot en estado {arm.state} (pausa/paro)")


def posicion(arm):
    c, pos = arm.get_position()  # Lee pose actual del efector
    if c != 0:
        raise RuntimeError(f"get_position fallo (code={c})")
    return pos


def chequeo(arm, que, detenido=False):
    if not arm.connected:  # Verifica enlace TCP/SDK
        raise RuntimeError(f"{que}: conexion perdida con el robot")
    revisar(arm, que)
    if detenido and arm.get_is_moving():  # Exige robot quieto si aplica
        raise RuntimeError(f"{que}: el robot sigue en movimiento")


def verificar_home(arm):
    chequeo(arm, "estado inicial", detenido=True)  # Solo lectura: no habilita motores
    pos = posicion(arm)
    print("\nPosicion actual:", pos)
    if not en_pose(pos, HOME):
        raise RuntimeError(f"el robot no esta en HOME (tolerancia {TOL_POS:.1f} mm / {TOL_ANG:.1f} deg)")


def inicializar(arm):
    for fn, arg, msg in [  # Activa motores, modo posición (0) y estado listo (0)
        (arm.motion_enable, True, "motion_enable fallo"),
        (arm.set_mode, 0, "set_mode fallo"),
        (arm.set_state, 0, "set_state fallo"),
    ]:
        code = fn(arg)
        if code != 0:
            raise RuntimeError(f"{msg}: {code}")
    time.sleep(1)
    chequeo(arm, "tras inicializar", detenido=True)


def solo_home(a):
    from xarm.wrapper import XArmAPI

    arm = XArmAPI(IP)
    try:
        verificar_home(arm)  # Comprueba HOME sin mover el robot
        print("HOME verificado (solo lectura, sin movimientos).")
        return "HOME_OK"
    finally:
        arm.disconnect()


def principal(a, d):
    limites_validos()
    if not a.auto or os.getenv("PICK_PLACE_AUTO") != "AUTORIZADO":  # Doble seguro para modo automático
        raise RuntimeError("Se requiere --auto y PICK_PLACE_AUTO=AUTORIZADO")
    if (
        LIMITES_TRABAJO is None
        or not TRAYECTORIAS_AUTORIZADAS
        or not SIGNO_CONFIRMADO
        or a.signo != SIGNO
    ):
        raise RuntimeError(
            "modo --auto deshabilitado: defina y valide LIMITES_TRABAJO, TRAYECTORIAS_AUTORIZADAS y SIGNO_CONFIRMADO en robot_pick_place.py"
        )

    _, _, pasos = trayectoria(d, a.signo)
    if LIMITES_TRABAJO:
        for txt, pose, vel, g in pasos:  # Filtra puntos fuera de la caja de trabajo
            if pose and fuera_de_limites(pose):
                raise RuntimeError("fuera de LIMITES_TRABAJO: " + txt)

    from xarm.wrapper import XArmAPI

    arm = XArmAPI(IP)
    moviendo = False  # Indica si hay un movimiento en curso para activar paro de emergencia si falla
    try:
        verificar_home(arm)
        inicializar(arm)

        for txt, pose, vel, g in pasos:  # Verifica cinemática inversa antes de mover
            if pose:
                c, _ = arm.get_inverse_kinematics(pose)
                if c != 0:
                    raise RuntimeError(f"punto inaccesible (IK code={c}): {txt}")

        if not -3 <= time.time() - a.id_ciclo <= a.edad_max:  # Revalida vigencia justo antes de iniciar
            raise RuntimeError("captura vencida antes del primer movimiento: solicite una nueva captura")

        os.makedirs(os.path.dirname(ARCHIVO_ID), exist_ok=True)
        with open(ARCHIVO_ID, "w") as archivo:  # Guarda id_ciclo ejecutado
            archivo.write(str(int(a.id_ciclo)))

        for i, (txt, pose, vel, g) in enumerate(pasos, 1):
            print(f"Paso {i}/{len(pasos)}: {txt}")
            chequeo(arm, f"antes del paso {i}", detenido=True)
            if g:
                code = arm.open_lite6_gripper() if g == "abrir" else arm.close_lite6_gripper()
                time.sleep(T_GRIPPER)
            else:
                moviendo = True
                code = arm.set_position(*pose, speed=vel, radius=-1, wait=True)  # Movimiento lineal bloqueante
            if code != 0:
                raise RuntimeError(f"paso {i} ({txt}): el SDK devolvio code={code}")
            chequeo(arm, f"despues del paso {i}", detenido=True)
            if pose:
                pos = posicion(arm)
                if not en_pose(pos, pose):  # Confirma llegada dentro de tolerancia
                    raise RuntimeError(f"paso {i} ({txt}): pose alcanzada {pos} distinta de la ordenada")
            moviendo = False

        print("\nSecuencia de movimientos COMPLETADA: robot detenido en HOME, sin errores del SDK.")
        print("Esto NO confirma la colocacion fisica de la pieza: el operador debe inspeccionarla. Nueva captura permitida.")
        return "SECUENCIA_OK"
    except KeyboardInterrupt:
        if moviendo:
            arm.emergency_stop()  # Freno de emergencia si se interrumpe moviendo
        raise Cancelado("interrumpido (Ctrl+C)")
    except Exception:
        if moviendo:
            arm.emergency_stop()  # Freno de emergencia ante cualquier error en movimiento
        raise
    finally:
        arm.disconnect()


def main():
    ap = argparse.ArgumentParser()  # Argumentos recibidos desde MATLAB / consola
    ap.add_argument("datos", nargs="*", type=float, help="clase Xp Yp Ap Xh Yh Ah (7 valores; ninguno con --solo-home)")
    ap.add_argument("--auto", action="store_true", help="sin confirmaciones por paso (exige LIMITES_TRABAJO y TRAYECTORIAS_AUTORIZADAS)")
    ap.add_argument("--solo-home", action="store_true", help="solo verifica que el robot este detenido en HOME")
    ap.add_argument("--id-ciclo", type=float)
    ap.add_argument("--id-solicitud", type=float)
    ap.add_argument("--signo", type=int, choices=(-1, 1), default=SIGNO)
    ap.add_argument("--edad-max", type=float, default=20.0, help="s; limite estricto PROVISIONAL del modo ciclos")
    ap.add_argument("--resultado", help="archivo donde se escribe SECUENCIA_OK/HOME_OK/CANCELADO/ERROR para MATLAB")
    a = ap.parse_args()

    estado = "ERROR"
    try:
        if not math.isfinite(a.edad_max) or not 0 < a.edad_max <= 20:
            raise RuntimeError("edad-max debe estar entre 0 y 20 s")
        if a.solo_home:
            estado = solo_home(a)
        else:
            if len(a.datos) != 7:
                raise RuntimeError("se requieren 7 valores de datosRobot")
            err = validar(a.datos, a)
            if err:
                raise RuntimeError("; ".join(err))
            estado = principal(a, a.datos)
    except Cancelado as c:
        estado = f"CANCELADO: {c}"
    except Exception as ex:
        estado = f"ERROR: {ex}. Sin regreso automatico a HOME: revise el robot."

    print("\nRESULTADO:", estado)
    if a.resultado:  # Reporta resultado a MATLAB
        id_resultado = int(a.id_ciclo) if (a.id_ciclo is not None and math.isfinite(a.id_ciclo)) else 0
        with open(a.resultado, "w") as archivo:
            archivo.write(f"{id_resultado} {estado}")

    sys.exit(0 if estado in ("SECUENCIA_OK", "HOME_OK") else 1)  # 0 = éxito, 1 = fallo


if __name__ == "__main__":
    main()
