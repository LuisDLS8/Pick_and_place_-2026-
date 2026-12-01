function sec = ts_pc_secretos()
% TS_PC_SECRETOS  Lee secrets.m (ignorado por Git) sin ejecutarlo ni imprimir claves.
% Devuelve visionID/visionW/visionR (canal de resultados) y ctrlID/ctrlW/ctrlR (canal de control).
% secrets.m: junto a este script (Descargas) o en ../config (repositorio: 03_codigo_final/config). No se mueve ni se copia.
carpeta = fileparts(mfilename('fullpath'));
cand = {fullfile(carpeta, 'secrets.m'), fullfile(carpeta, '..', 'config', 'secrets.m')};
archivo = '';
for k = 1:numel(cand), if isfile(cand{k}), archivo = cand{k}; break, end, end
if isempty(archivo)
    error('Falta secrets.m (junto a ts_pc_secretos.m o en la carpeta config). Copie secrets_ejemplo.m como secrets.m y rellene los datos.');
end
txt = fileread(archivo);
sec.visionID = leerNum(txt, 'tsChannelID');
sec.visionW  = leerCad(txt, 'tsWriteKey');
sec.visionR  = leerCad(txt, 'tsReadKey');
sec.ctrlID   = leerNum(txt, 'tsCtrlChannelID');
sec.ctrlW    = leerCad(txt, 'tsCtrlWriteKey');
sec.ctrlR    = leerCad(txt, 'tsCtrlReadKey');
if sec.visionID <= 0 || sec.ctrlID <= 0 || any(cellfun(@numel, {sec.visionW, sec.visionR, sec.ctrlW, sec.ctrlR}) ~= 16)
    error('secrets.m incompleto: revise los dos Channel ID y las cuatro claves (16 caracteres).');
end
end

function v = leerNum(txt, nombre)
    t = regexp(txt, ['^\s*' nombre '\s*=\s*(\d+)'], 'tokens', 'once', 'lineanchors');
    if isempty(t), v = 0; else, v = str2double(t{1}); end
end

function v = leerCad(txt, nombre)
    t = regexp(txt, ['^\s*' nombre '\s*=\s*[''"]([^''"]*)[''"]'], 'tokens', 'once', 'lineanchors');
    if isempty(t), v = ''; else, v = t{1}; end
end
