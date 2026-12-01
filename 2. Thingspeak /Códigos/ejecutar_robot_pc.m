function estado = ejecutar_robot_pc(datosRobot, idCiclo, real, pythonExe, auto)
% EJECUTAR_ROBOT_PC  Llama a robot_pick_place.py con los 7 valores de datosRobot y espera su resultado.
% PROPUESTO, sin probar en Windows. Python no consulta ThingSpeak. Abre una consola para las confirmaciones.
%   real = false (por omision): SIMULACION, no se conecta al robot. real = true: Pick and Place fisico supervisado.
%   datosRobot = [] (con idCiclo = 0): solo verifica que el robot este detenido en HOME, sin mover nada.
%   auto = true: sin confirmaciones por paso (modo robot_auto; exige limites y trayectorias autorizados en el .py).
%   pythonExe: python del entorno con xarm-python-sdk, p. ej. 'C:\Users\USUARIO\lite6_env\Scripts\python.exe'.
%     Si se omite: variable de entorno PICK_PLACE_PYTHON (setenv('PICK_PLACE_PYTHON', ruta)) o 'python'.
%   robot_pick_place.py se busca en la carpeta de este archivo, y en la carpeta actual.
if nargin < 3, real = false; end
if nargin < 5, auto = false; end
if nargin < 4 || isempty(pythonExe), pythonExe = getenv('PICK_PLACE_PYTHON'); end
if isempty(pythonExe), pythonExe = 'python'; end
carpeta = fileparts(mfilename('fullpath'));
cand = {fullfile(carpeta, 'robot_pick_place.py'), fullfile(pwd, 'robot_pick_place.py')};
script = '';
for k = 1:numel(cand), if isfile(cand{k}), script = cand{k}; break, end, end
if isempty(script), error('No se encontro robot_pick_place.py (colóquelo junto a ejecutar_robot_pc.m).'); end
archivoRes = fullfile(tempdir, sprintf('robot_resultado_%.0f.txt', idCiclo));   % exclusivo de esta captura
if isfile(archivoRes), delete(archivoRes); end
if isempty(datosRobot), args = '--solo-home'; else, args = sprintf('%.6f ', datosRobot(1:7)); end
args = [args sprintf(' --id-ciclo %.0f --resultado "%s"', idCiclo, archivoRes)];
if ~real, args = [args ' --simular']; end
if auto, args = [args ' --auto']; fin = 'if errorlevel 1 pause'; else, fin = 'pause'; end   % auto: la ventana solo espera si hubo error
fprintf('Python: %s\n', pythonExe);
system(sprintf('start "Robot Pick and Place" /wait cmd /s /c ""%s" "%s" %s & %s"', pythonExe, script, args, fin));
estado = 'ERROR: Python no escribio resultado';
if isfile(archivoRes)
    t = strtrim(fileread(archivoRes));  delete(archivoRes);
    [id, resto] = strtok(t);
    if str2double(id) == idCiclo, estado = strtrim(resto);
    else, estado = 'ERROR: el resultado no corresponde a esta solicitud'; end
end
fprintf('Resultado del robot: %s\n', estado);
end
