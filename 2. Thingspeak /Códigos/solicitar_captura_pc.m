function solicitar_captura_pc(modo, datosEsperados, maxCiclos)
% SOLICITAR_CAPTURA_PC  Lado PC de la comunicacion bidireccional: publica solicitudes en el canal de control y
% valida el resultado que publica la Raspberry Pi (agente ts_agente.sh + ELF). NO mueve el robot.
% PROPUESTO: el modo 'ciclos' no se ha ejecutado. Requiere config/secrets.m con los dos canales.
%   solicitar_captura_pc('nueva')       solicitud nueva; valida el resultado y lo compara con los datos de prueba
%                                       del ELF prueba_thingspeak_pi (sin camara).
%   solicitar_captura_pc('nueva', [])   igual, con vision real: no compara con coordenadas fijas y muestra la pareja.
%   solicitar_captura_pc('repetir')     vuelve a publicar el ULTIMO idSolicitud: el agente debe rechazarlo.
%   solicitar_captura_pc('antigua')     publica un id de hace 120 s: el agente debe rechazarlo.
%   solicitar_captura_pc('detener')     comando 0: el agente detiene las nuevas capturas (NO es un paro de emergencia).
%   solicitar_captura_pc('ciclos', [], N)  simula hasta N ciclos consecutivos (por omision hasta que se escriba q):
%       solicitud -> resultado validado -> "robot SIMULADO" -> Enter -> siguiente solicitud. Una sola solicitud pendiente.
%       Limites PROVISIONALES de la simulacion: captura <= 20 s al recibir, captura -> publicacion <= 10 s.
%       SIN_PAR: no se reutilizan coordenadas; tras 3 capturas seguidas sin pareja se detiene (no significa "todo colocado").
%       Cualquier error, resultado vencido o invalido detiene la simulacion. Deja datosRobot (1x7 o []) y
%       historialCiclos ([idSolicitud idCiclo datosRobot]) en el workspace base.
%   solicitar_captura_pc('robot_sim')   UNA captura con los limites estrictos de 'ciclos' y, si hay pareja, llama a
%   solicitar_captura_pc('robot_real')  ejecutar_robot_pc (Python): simulacion sin movimientos / Pick and Place fisico
%       supervisado. Un solo ciclo; ante SIN_PAR o error no hay movimiento ni segundo ciclo.
%   solicitar_captura_pc('robot_auto')        ciclos Pick and Place SIN Enter hasta 3 SIN_PAR seguidos (el contador se reinicia con cada
%   solicitar_captura_pc('robot_auto', [], N)  pareja valida); con N se limita a N solicitudes de captura. DESHABILITADO
%       salvo setenv('PICK_PLACE_AUTO','AUTORIZADO'); ademas robot_pick_place.py exige limites de trabajo y trayectorias
%       autorizados. Antes de cada captura verifica HOME; solo pide otra captura tras 'SECUENCIA_OK' (HOME verificado; no confirma la colocacion fisica). Se detiene ante
%       cualquier error/cancelacion/resultado inesperado (sin regreso automatico a HOME, sin reintentos) o 3 SIN_PAR seguidos
%       (no significa "todas colocadas"). Falta de progreso: si tras SECUENCIA_OK la siguiente captura trae la misma clase en la misma
%       posicion (< 5 mm) se detiene SIN mover el robot. Cancelar: Ctrl+C, o crear %TEMP%\robot_parar.txt (se atiende al terminar el ciclo). Secuencia completada != pieza colocada: la inspecciona el operador. 'robot_auto_sim' = igual pero sin conectar ni mover el robot.
if nargin < 1, modo = 'nueva'; end
if nargin < 2, datosEsperados = [3, 217.4, 92.3, 48.5, 292.3, -202.2, 44.9]; end   % ELF de prueba (sin camara)
if nargin < 3, maxCiclos = Inf; end
tEspera = 60;  tPausa = 5;  tolReloj = 3;  vigPubl = 40;  maxSinPar = 3;

sec = ts_pc_secretos();
archivoId = fullfile(prefdir, 'ts_ultima_solicitud.txt');

if strcmp(modo, 'ciclos') || strncmp(modo, 'robot_', 6)
    if strncmp(modo, 'robot_', 6) && ~strncmp(modo, 'robot_auto', 10), maxCiclos = 1; end
    if strcmp(modo, 'robot_auto') && ~strcmp(getenv('PICK_PLACE_AUTO'), 'AUTORIZADO')
        error('Modo automatico deshabilitado: el operador debe autorizarlo con setenv(''PICK_PLACE_AUTO'',''AUTORIZADO'') tras las pruebas fisicas.');
    end
    ciclos(sec, maxCiclos, tEspera, tPausa, tolReloj, vigPubl, maxSinPar, modo);
    return
end

baseEntry = entradaBase(sec);                       % entrada actual del canal de resultados
switch modo
    case 'nueva',   id = ts_pc_nuevo_id(sec.ctrlID, sec.ctrlR);  cmd = 1;
    case 'repetir'
        if ~isfile(archivoId), error('No hay un idSolicitud previo que repetir.'); end
        id = str2double(strtrim(fileread(archivoId)));  cmd = 1;
    case 'antigua', id = floor(posixtime(datetime('now','TimeZone','UTC'))) - 120;  cmd = 1;
    case 'detener', id = ts_pc_nuevo_id(sec.ctrlID, sec.ctrlR);  cmd = 0;
    otherwise, error('Modo no valido: use nueva, repetir, antigua, detener, ciclos, robot_sim, robot_real, robot_auto o robot_auto_sim.');
end

[eid, ~, ~] = ts_pc_escribir('control', sec.ctrlW, [id cmd], '');
if eid <= 0
    error('No se confirmo la publicacion de la solicitud (sin entry_id valido). No se reintenta con otro id: revise Internet y claves.');
end
fprintf('Solicitud publicada: idSolicitud %.0f, comando %d, entry_id %d (modo %s)\n', id, cmd, eid, modo);
if strcmp(modo, 'detener'), fprintf('Comando de parada enviado. Compruebe en la Pi que el agente termino.\n'); return, end

fprintf('Esperando hasta %d s el resultado en el canal de resultados...\n', tEspera);
r = esperarResultado(sec, baseEntry, tEspera, tPausa);

if strcmp(modo, 'nueva')
    if ~reportar('Llego un resultado nuevo', ~isempty(r))
        fprintf('Sin resultado: pare y revise el agente/Internet. No se repite la solicitud con el mismo id.\n'); return
    end
    v = evaluar(r, id, 0, struct('coher', 120, 'edadCap', Inf), tolReloj, vigPubl);
    mostrarChecks(v);
    if ~isempty(datosEsperados)
        reportar('Los ocho campos coinciden con los datos de prueba conocidos', all(abs(r.campos(2:8) - datosEsperados) < 1e-6));
    end
    fprintf('Resultado: entry_id %d, idCiclo %.0f\n[%s] %s\n', r.entryId, r.campos(1), v.tipo, v.msg);
else
    reportar('No se publico un resultado nuevo (la solicitud se rechazo)', isempty(r));
    fprintf('Confirme tambien en el registro del agente: "RECHAZADA".\n');
end
end

% =====================================================================
function ciclos(sec, maxCiclos, tEspera, tPausa, tolReloj, vigPubl, maxSinPar, modo)
    robot = strncmp(modo, 'robot_', 6);  auto = strncmp(modo, 'robot_auto', 10);
    fisico = any(strcmp(modo, {'robot_real', 'robot_auto'}));  okEsperado = 'SECUENCIA_OK';  if ~fisico, okEsperado = 'SIMULACION_OK'; end
    lim = struct('coher', 10, 'edadCap', 20);       % PROVISIONALES (simulacion), no validos para mover el robot
    ultimoIdCiclo = 0;  sinPar = 0;  n = 0;  historial = zeros(0, 9);
    ultima = [];  tolRepet = 5;                     % ultima pareja ejecutada [clase Xp Yp] y tolerancia (mm) de "misma posicion"
    archivoParar = fullfile(tempdir, 'robot_parar.txt');
    if auto && isfile(archivoParar), delete(archivoParar); end
    assignin('base', 'datosRobot', []);
    if ~robot, fprintf('Simulacion de ciclos (robot SIMULADO). q + Enter o Ctrl+C para terminar.\n'); end
    while n < maxCiclos
        if auto && isfile(archivoParar)
            delete(archivoParar);  fprintf('Cancelado por el operador (robot_parar.txt). Proceso detenido.\n');  break
        end
        n = n + 1;
        fprintf('\n=== Ciclo %d ===\n', n);
        if auto && fisico     % el robot debe estar detenido en HOME ANTES de pedir otra captura
            if ~strcmp(ejecutar_robot_pc([], 0, true, [], true), 'HOME_OK')
                fprintf('ERROR: no se pudo verificar HOME. Proceso detenido (sin movimientos).\n');  break
            end
        end
        assignin('base', 'datosRobot', []);     % nunca quedan coordenadas del ciclo anterior (SIN_PAR, error o vencido)
        try
            baseEntry = entradaBase(sec);
            id = ts_pc_nuevo_id(sec.ctrlID, sec.ctrlR);
        catch
            fprintf('ERROR: sin comunicacion con ThingSpeak al preparar la solicitud. Simulacion detenida.\n');  break
        end
        [eid, ~, ~] = ts_pc_escribir('control', sec.ctrlW, [id 1], '');
        if eid <= 0
            fprintf('ERROR: no se confirmo la publicacion de la solicitud. Simulacion detenida (no se reintenta).\n');  break
        end
        fprintf('Solicitud %.0f publicada (entry_id %d). Esperando resultado (max %d s)...\n', id, eid, tEspera);
        r = esperarResultado(sec, baseEntry, tEspera, tPausa);
        if isempty(r)
            fprintf('ERROR: no llego resultado. Simulacion detenida; la solicitud no se repite. Revise el agente.\n');  break
        end
        v = evaluar(r, id, ultimoIdCiclo, lim, tolReloj, vigPubl);
        mostrarChecks(v);
        if ~all(v.ok)
            fprintf('ERROR: resultado invalido o vencido. Simulacion detenida: se requiere intervencion del operador.\n');  break
        end
        ultimoIdCiclo = r.campos(1);
        if strcmp(v.tipo, 'SIN_PAR')
            sinPar = sinPar + 1;
            if robot && ~auto, fprintf('SIN_PAR: no hay coordenadas ni movimiento del robot.\n');  break, end
            fprintf('SIN_PAR (%d/%d capturas consecutivas). No hay coordenadas.\n', sinPar, maxSinPar);
            if sinPar >= maxSinPar
                fprintf('Tres capturas seguidas sin pareja: proceso detenido. No se interpreta como piezas colocadas; decide el operador.\n');  break
            end
            continue
        end
        sinPar = 0;
        datosRobot = r.campos(2:8);
        assignin('base', 'datosRobot', datosRobot);
        historial(end+1, :) = [id, r.campos(1), datosRobot]; %#ok<AGROW>
        fprintf('%s\n', v.msg);
        if auto && ~isempty(ultima) && ultima(1) == datosRobot(1) && hypot(datosRobot(2) - ultima(2), datosRobot(3) - ultima(3)) < tolRepet
            fprintf('FALTA DE PROGRESO: la clase %d sigue en (%.1f, %.1f) tras intentar colocarla. Proceso detenido SIN mover el robot (sin reintentos).\n', ultima(1), ultima(2), ultima(3));
            assignin('base', 'datosRobot', []);  break
        end
        if robot
            estado = ejecutar_robot_pc(datosRobot, r.campos(1), fisico, [], auto);
            if ~auto, break, end                                                    % supervisado: un solo ciclo
            if ~strcmp(estado, okEsperado)
                fprintf('ERROR: el ciclo no termino en SECUENCIA_OK (%s). Proceso detenido: sin regreso automatico a HOME ni reintentos.\n', estado);  break
            end
            ultima = datosRobot(1:3);
            continue                                                                % HOME verificado: se puede pedir otra captura
        end
        fprintf('[SIMULADO] El robot tomaria la pieza, la colocaria en el hueco y regresaria a espera (sin movimiento fisico).\n');
        s = input('Enter = el robot termino y regreso a espera | q + Enter = terminar: ', 's');
        if strcmpi(strtrim(s), 'q'), fprintf('Simulacion terminada por el operador.\n');  break, end
    end
    assignin('base', 'historialCiclos', historial);
    fprintf('\nCiclos: %d solicitados, %d con pareja.\n', n, size(historial, 1));
end

function baseEntry = entradaBase(sec)
    r = ts_pc_leer(sec.visionID, sec.visionR);      % si falla, el error detiene el proceso (no se asume nada)
    baseEntry = 0;
    if ~isempty(r), baseEntry = r.entryId; end
end

function r = esperarResultado(sec, baseEntry, tEspera, tPausa)
    t0 = tic;  r = [];
    while toc(t0) < tEspera
        pause(tPausa);
        try, x = ts_pc_leer(sec.visionID, sec.visionR); catch, x = []; end
        if ~isempty(x) && x.entryId > baseEntry, r = x;  return, end
    end
end

function v = evaluar(r, id, ultimoIdCiclo, lim, tolReloj, vigPubl)
% Comprobaciones del resultado de la solicitud 'id'. v.ok (todas deben ser true), v.nombres, v.tipo, v.msg.
    ahora = posixtime(datetime('now','TimeZone','UTC'));
    creado = posixtime(r.creado);  idc = r.campos(1);  rq = rqDe(r.status);
    [v.tipo, v.msg] = interpretar(r.campos);
    v.nombres = {sprintf('status = RQ=%.0f corresponde a la solicitud', rq), ...
        sprintf('Captura posterior a la solicitud (idCiclo - idSolicitud = %.0f s)', idc - id), ...
        'idCiclo mayor que el del ciclo anterior (sin duplicados)', ...
        sprintf('Publicacion vigente (created_at - idSolicitud = %.0f s, max %d s)', creado - id, vigPubl), ...
        sprintf('Coherencia captura -> publicacion (%.0f s, max %g s)', creado - idc, lim.coher), ...
        sprintf('Antiguedad de captura al recibir (%.0f s, max %g s)', ahora - idc, lim.edadCap), ...
        sprintf('Contenido valido (%s)', v.tipo)};
    v.ok = [rq == id, idc >= id - tolReloj, idc > ultimoIdCiclo, creado - id <= vigPubl, ...
        creado - idc >= -5 && creado - idc <= lim.coher, ahora - idc >= -5 && ahora - idc <= lim.edadCap, ...
        any(strcmp(v.tipo, {'PAR', 'SIN_PAR'}))];
end

function mostrarChecks(v)
    for k = 1:numel(v.ok), reportar(v.nombres{k}, v.ok(k)); end
end

function [tipo, msg] = interpretar(c)
% Clases 1..7 como vision_ciclos.m; -1 = SIN_PAR. Orientaciones NaN solo validas en el circulo (clase 1).
    if c(2) == -1
        if all(isnan(c(3:8))), tipo = 'SIN_PAR'; msg = 'Sin parejas disponibles: no hay coordenadas.';
        else, tipo = 'INVALIDO'; msg = 'clase -1 con coordenadas.'; end
    elseif ~any(c(2) == 1:7),                    tipo = 'INVALIDO'; msg = 'Clase fuera de 1..7.';
    elseif ~all(isfinite(c([3 4 6 7]))),         tipo = 'INVALIDO'; msg = 'Coordenadas X/Y no finitas.';
    elseif c(2) == 1 && ~all(isnan(c([5 8]))),   tipo = 'INVALIDO'; msg = 'Circulo con orientacion.';
    elseif c(2) ~= 1 && ~all(isfinite(c([5 8]))), tipo = 'INVALIDO'; msg = 'Orientacion no finita en figura no circular.';
    else
        tipo = 'PAR';
        msg = sprintf('%s | pieza X %.1f mm, Y %.1f mm, ang %s | hueco X %.1f mm, Y %.1f mm, ang %s', nombreFigura(c(2)), ...
            c(3), c(4), textoAng(c(5)), c(6), c(7), textoAng(c(8)));
    end
end

function t = textoAng(a)
    if isnan(a), t = 'n/d (circulo)'; else, t = sprintf('%.1f deg', a); end
end

function n = nombreFigura(clase)
    nombres = {'Circulo','Triangulo','Cuadrado','Pentagono','Hexagono','Estrella 4 picos','Estrella 6 picos'};
    n = nombres{clase};
end

function ok = reportar(nombre, cond)
    ok = logical(cond);
    if ok, s = 'OK  '; else, s = 'FALLA'; end
    fprintf('  [%s] %s\n', s, nombre);
end

function rq = rqDe(status)
    t = regexp(status, '^RQ=(\d+)$', 'tokens', 'once');
    if isempty(t), rq = NaN; else, rq = str2double(t{1}); end
end
