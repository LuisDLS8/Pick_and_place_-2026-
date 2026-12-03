%Función auxiliar para la obtención del tiempo UNIX
function t = ts_tiempo_unix() %#codegen

    %Inclusión de la librería de tiempo de C
    coder.cinclude('time.h');
    tt = int64(0);

    %Obtención del tiempo UNIX de la Raspberry
    tt = coder.ceval('time', coder.opaque('void*', 'NULL'));
    t = double(tt);
end