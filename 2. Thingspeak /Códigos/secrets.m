% secrets_ejemplo.m - PLANTILLA (sin claves reales).
% Copiar este archivo como config/secrets.m (ignorado por Git) y rellenar.
% NUNCA subir config/secrets.m, ni pegar las claves en chats o commits.
tsChannelID = 0;                    % Channel ID numerico (ej. 1234567)
tsWriteKey  = 'XXXXXXXXXXXXXXXX';   % Write API Key (16 caracteres). Solo para pruebas desde la PC;
                                    % la Raspberry usa su propio archivo local.
tsReadKey   = 'XXXXXXXXXXXXXXXX';   % Read API Key (16 caracteres). Para recibir en la PC.

% --- Segundo canal ThingSpeak "pick_and_place_control" (PC -> Pi), etapa bidireccional ---
tsCtrlChannelID = 0;                    % Channel ID del canal de control
tsCtrlWriteKey  = 'XXXXXXXXXXXXXXXX';   % Write API Key del canal de control (solo la PC)
tsCtrlReadKey   = 'XXXXXXXXXXXXXXXX';   % Read API Key del canal de control (la PC y la Pi)
