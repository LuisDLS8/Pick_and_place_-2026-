function e = ts_pc_leer(canal, rkey)
% TS_PC_LEER  Ultima entrada del canal (feeds/last.json?status=true). [] si el canal esta vacio.
% e.campos (1x8, vacio = NaN), e.entryId, e.creado (UTC), e.status (texto o '').
r = webread(sprintf('https://api.thingspeak.com/channels/%d/feeds/last.json', canal), ...
    'api_key', rkey, 'status', 'true', weboptions('Timeout', 20));
if ~isstruct(r) || ~isfield(r, 'entry_id')
    e = [];  return
end
e.campos = NaN(1,8);
for k = 1:8
    f = sprintf('field%d', k);
    if isfield(r, f) && ~isempty(r.(f))
        e.campos(k) = str2double(string(r.(f)));
    end
end
e.entryId = double(r.entry_id);
e.creado  = datetime(r.created_at, 'InputFormat', 'yyyy-MM-dd''T''HH:mm:ss''Z''', 'TimeZone', 'UTC');
e.status  = '';
if isfield(r, 'status') && ~isempty(r.status), e.status = char(string(r.status)); end
end
