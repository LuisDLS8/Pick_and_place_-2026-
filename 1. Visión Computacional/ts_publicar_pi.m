%Función auxiliar para la publicación de datos en ThingSpeak
function codigo = ts_publicar_pi(fila, idCiclo) %#codegen

    %Inclusión de la librería estándar de C
    coder.cinclude('stdlib.h');

    %Construcción del comando para el envío de datos
    cmd = ['sh "$HOME/ts_send.sh" ' sprintf('%d', int32(fila(1))) ' ' txt(fila(2)) ' ' txt(fila(3)) ' ' ...
           txt(fila(4)) ' ' txt(fila(5)) ' ' txt(fila(6)) ' ' txt(fila(7)) ' ' sprintf('%.0f', idCiclo)];

    %Ejecución del comando y obtención del estado de publicación
    estado = int32(0);
    estado = coder.ceval('system', [cmd char(0)]);
    codigo = int32(floor(double(estado) / 256));
    fprintf('%s\n', textoCodigo(codigo));
end

%Conversión de características a cadenas de texto
function t = txt(v)
    if isnan(v)
        t = '-';
    else
        t = sprintf('%.2f', v);
    end
end

%Asignación del mensaje correspondiente al estado de publicación
function t = textoCodigo(codigo)
    switch codigo
        case 0
            t = 'ts_send.sh: entry_id valido.';
        case 2
            t = 'ts_send.sh ERROR: argumentos invalidos.';
        case 3
            t = 'ts_send.sh ERROR: falta o es invalida la clave en $HOME/.thingspeak/write_key.';
        case 4
            t = 'ts_send.sh ERROR: reloj sin sincronizar o idCiclo fuera de rango.';
        case 5
            t = 'ts_send.sh ERROR: fallo de red o de curl tras los reintentos.';
        case 6
            t = 'ts_send.sh ERROR: ThingSpeak no acepto la actualizacion (entry_id 0) tras los reintentos.';
        case 127
            t = 'ERROR: no se encontro $HOME/ts_send.sh o sh.';
        otherwise
            t = 'ERROR: codigo de salida inesperado.';
    end
end