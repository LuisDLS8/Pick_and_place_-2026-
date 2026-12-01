function [entryId, intentos, tEscritura] = ts_pc_escribir(etiqueta, wkey, valores, status)
% TS_PC_ESCRIBIR  Un HTTP POST a /update.json con los campos no-NaN (y status si no esta vacio).
% Respeta >= 16 s entre escrituras del mismo canal ('etiqueta'), maximo 3 intentos.
% Devuelve entryId > 0 solo si ThingSpeak lo confirma (0 si no). tEscritura = hora UNIX del ultimo intento.
% No imprime claves ni mensajes de error de webwrite.
persistent ultima
if isempty(ultima), ultima = containers.Map('KeyType', 'char', 'ValueType', 'double'); end
fmt = {'%.0f','%d','%.2f','%.2f','%.2f','%.2f','%.2f','%.2f'};
args = {'api_key', wkey};
for k = 1:numel(valores)
    if ~isnan(valores(k))
        args = [args, {sprintf('field%d', k), sprintf(fmt{k}, valores(k))}]; %#ok<AGROW>
    end
end
if ~isempty(status), args = [args, {'status', status}]; end
opt = weboptions('Timeout', 20);
entryId = 0;  tEscritura = NaN;
for intentos = 1:3
    if isKey(ultima, etiqueta)
        falta = 16 - (posixtime(datetime('now','TimeZone','UTC')) - ultima(etiqueta));
        if falta > 0
            fprintf('  (esperando %.0f s: limite de ThingSpeak por canal)\n', ceil(falta));
            pause(falta);
        end
    end
    try
        r = webwrite('https://api.thingspeak.com/update.json', args{:}, opt);
        ok = isstruct(r) && isfield(r,'entry_id') && isnumeric(r.entry_id) && isscalar(r.entry_id) && r.entry_id > 0;
    catch
        ok = false;
    end
    tEscritura = posixtime(datetime('now','TimeZone','UTC'));
    ultima(etiqueta) = tEscritura;
    if ok
        entryId = double(r.entry_id);
        return
    end
end
end
