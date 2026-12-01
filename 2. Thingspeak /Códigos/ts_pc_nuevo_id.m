function id = ts_pc_nuevo_id(ctrlID, ctrlR)
% TS_PC_NUEVO_ID  idSolicitud estrictamente creciente, tambien tras reiniciar la PC o MATLAB:
% id = max(hora UNIX actual, ultimo id guardado + 1, ultimo id del canal de control + 1).
% El ultimo id se guarda en prefdir (fuera del repositorio). Sin lectura del canal no se genera id.
archivo = fullfile(prefdir, 'ts_ultima_solicitud.txt');
ultimo = 0;
if isfile(archivo), ultimo = str2double(strtrim(fileread(archivo))); end
try
    e = ts_pc_leer(ctrlID, ctrlR);
catch
    error('No se pudo leer el canal de control (Internet, ID o clave): no se genera idSolicitud.');
end
if ~isempty(e) && isfinite(e.campos(1)), ultimo = max(ultimo, e.campos(1)); end
ahora = floor(posixtime(datetime('now','TimeZone','UTC')));
id = max(ahora, ultimo + 1);
if id > ahora + 60
    error('El ultimo idSolicitud (%.0f) esta mas de 60 s en el futuro: revise el reloj de la PC.', ultimo);
end
fid = fopen(archivo, 'w');  fprintf(fid, '%.0f\n', id);  fclose(fid);
end
