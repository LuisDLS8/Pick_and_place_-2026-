% Código de visión dentro de la rasp
function vision_thingspeak_pi()

% Inicialización de cámara
nombreCamara = '/dev/video0';   
resolucion = '640x480';
cuadrosDescarte = 5;

% Declaración de la región de interés (roi) y colores de detección
roi = [0.052 0.39; 0.731 0.39; 0.731 0.811; 0.06 0.811];   
hsvMin = [95 100 20; 40 50 35] ./ [180 255 255];           
hsvMax = [130 255 255; 95 255 255] ./ [180 255 255];

%Parámetros de control de procesamiento
lado = 3;
areaMin = [400 250];
maxRegiones = 12;

%Parámetros de clasificación
solidezEstrella = 0.90;
ampCirculo = 0.03;
nAngulos = 48;
ampMinAngulo = 0.04;
pasoOrient = 10;

%Parámetros de acertación
duracionCiclo = 3;
frecMin = 0.40;   
desvMaxMm = 2.0;
desvMaxAng = 10;
frecEnBaseMax = 0;
kClase = [0 3 4 5 6 4 6]';

% Extrae los valores de calibración importados
cal = coder.load('calibracion_params.mat', 'Hom', 'resolucion', 'puntosPixeles');
Hom = cal.Hom;                  % Transformación de variables 
resCal = cal.resolucion;           
pxCal = cal.puntosPixeles;        % 4 puntos de calibración
kCal = convhull(pxCal(:,1), pxCal(:,2));   % región calibrada

% Utiliza los 5 cuadros de descarte para validar la calibración
r = raspi;
cam = webcam(r, nombreCamara, resolucion);
for i = 1:cuadrosDescarte
    snapshot(cam);
end
frame = snapshot(cam);
[alto, ancho, ~] = size(frame);

calibValida = (resCal(1) == ancho) && (resCal(2) == alto);
if ~calibValida
    fprintf('La calibracion es de %dx%d y la camara entrega %dx%d: coordenadas invalidas (NaN).\n', int32(resCal(1)), int32(resCal(2)), int32(ancho), int32(alto));
end

% Establecer el ROI fijo dentro del área de trabajo
roiX = roi(:,1) * ancho;
roiY = roi(:,2) * alto;
x1 = max(1, floor(min(roiX)));   x2 = min(ancho, ceil(max(roiX)));
y1 = max(1, floor(min(roiY)));   y2 = min(alto,  ceil(max(roiY)));
mascaraROI = poly2mask(roiX, roiY, alto, ancho);
mascaraROI = mascaraROI(y1:y2, x1:x2);
elemento = true(lado, lado);

% Variables de control de características por ciclo
datos = zeros(maxRegiones, 12, 2);   % [clase cx cy area solidez esquinas amp angImg Xmm Ymm angRobot fuera]
n = zeros(1, 2);
nOk = zeros(7, 2);   nAmb  = zeros(7, 2);   nFueraAc = zeros(7, 2);
muX = zeros(7, 2);   m2X   = zeros(7, 2);
muY = zeros(7, 2);   m2Y   = zeros(7, 2);
sumC = zeros(7, 2);   sumS  = zeros(7, 2);   nAng = zeros(7, 2);
nDisp = zeros(7, 1);   nEnBase = zeros(7, 1);
nFrame = 0;

%Ciclo principal de captura de imagenes
tCiclo = tic; %Cronometro de tiempo de ejecución por ciclo
terminaCiclo = false;

while ~terminaCiclo
    %Toma una imagen y las recorta a los límites del ROI
    nFrame = nFrame + 1;
    frame = snapshot(cam);
    imagenROI = frame(y1:y2, x1:x2, :);

    %Procesamiento hsv de la imagen recortada
    hsv = rgb2hsv(imagenROI);
    H = hsv(:,:,1);   S = hsv(:,:,2);   V = hsv(:,:,3);
    datos(:) = 0;

    for ic = 1:2
        %Creación de máscaras y procesamiento de erosión y dilatación
        m = H >= hsvMin(ic,1) & H <= hsvMax(ic,1) & ...
            S >= hsvMin(ic,2) & S <= hsvMax(ic,2) & ...
            V >= hsvMin(ic,3) & V <= hsvMax(ic,3) & mascaraROI;
        m = imopen(m, elemento);
        m = imclose(m, elemento);
        m = imfill(m, 'holes');
        m = bwareaopen(m, areaMin(ic));

        %Identificación de regiones
        L = bwlabel(m, 8);
        st = regionprops(L, 'Area', 'Centroid');  
        bordes = bwperim(m, 8);
        n(ic) = min(numel(st), maxRegiones);

        %Análisis individual de cada figura
        for i = 1:n(ic)
            cen = st(i).Centroid;
            %Obtención del contorno
            [fy, fx] = find(L == i & bordes);
            fy = fy(:);   fx = fx(:);                    
            dx = fx - cen(1);
            dy = fy - cen(2);
            sector = min(max(ceil((atan2(dy, dx) + pi) / (2*pi) * nAngulos), 1), nAngulos);
            perfil = accumarray(sector, sqrt(dx.^2 + dy.^2), [nAngulos 1], @max);
            perfil(perfil == 0) = NaN;
            perfil = fillmissing(perfil, 'linear', 'EndValues', 'nearest');
            perfil = perfil / mean(perfil);

            %Clasificación
            Fc = fft(perfil);
            F = 2 * abs(Fc) / nAngulos;
            [amp, k] = max(F(4:7));
            esquinas = k + 2;

            [solidez, ~] = solidez_convexa(fx, fy, st(i).Area);

            clase = 0;
            if solidez < solidezEstrella
                if esquinas == 4
                    clase = 6;
                elseif esquinas == 6
                    clase = 7;
                end
            elseif amp < ampCirculo
                clase = 1;
            else
                clase = esquinas - 1;
            end

            %Cálculo de la orientación de la figura
            angulo = NaN;
            if clase > 1 && amp >= ampMinAngulo
                esq = -pi + pi/nAngulos - angle(Fc(esquinas + 1)) / esquinas;
                angulo = mod(-rad2deg(esq), 360 / esquinas);
            end

            %Transformación del centroide a coordenadas de la imagen original
            cxp = cen(1) + x1 - 1;
            cyp = cen(2) + y1 - 1;

            %Transformación de coordenadas a milímetros
            Xm = NaN;   Ym = NaN;
            if calibValida
                q = Hom * [cxp; cyp; 1];
                Xm = q(1) / q(3);
                Ym = q(2) / q(3);
            end

            %Transformación de la orientación al plano calibrado
            angRobot = NaN;
            if calibValida && ~isnan(angulo)
                q2 = Hom * [cxp + pasoOrient*cosd(angulo); cyp - pasoOrient*sind(angulo); 1];
                angRobot = mod(atan2d(q2(2)/q2(3) - Ym, q2(1)/q2(3) - Xm), 360 / esquinas);
            end

            %Validación de la región calibrada y almacenamiento de características
            fueraReg = ~calibValida || ~inpolygon(cxp, cyp, pxCal(kCal,1), pxCal(kCal,2));

            datos(i,:,ic) = [clase, cxp, cyp, st(i).Area, solidez, esquinas, amp, angulo, ...
                             Xm, Ym, angRobot, fueraReg];
        end
    end

    %Validación de detecciones por clase
    nDet   = zeros(7, 2);
    valida = false(7, 2);
    cxPix  = NaN(7, 2);   cyPix = NaN(7, 2);
    Xmm    = NaN(7, 2);   Ymm   = NaN(7, 2);
    angRob = NaN(7, 2);
    areaCl = NaN(7, 2);   fuera  = false(7, 2);
    for ic = 1:2
        for c = 1:7
            idx = find(datos(1:n(ic),1,ic) == c);
            nDet(c,ic) = numel(idx);
            if numel(idx) == 1
                j = idx(1);                              
                valida(c,ic) = true;
                cxPix(c,ic)  = datos(j,2,ic);    cyPix(c,ic) = datos(j,3,ic);
                areaCl(c,ic) = datos(j,4,ic);
                Xmm(c,ic)    = datos(j,9,ic);    Ymm(c,ic)   = datos(j,10,ic);
                angRob(c,ic) = datos(j,11,ic);
                fuera(c,ic)  = datos(j,12,ic) > 0;
            end
        end
    end

    orientValida = valida & ~isnan(angRob);

    %Identificación de piezas en la base y disponibilidad de parejas
    enBase = false(7, 1);
    radHueco = sqrt(areaCl(:,2) / pi);
    for c = 1:7
        enBase(c) = any(hypot(cxPix(c,1) - cxPix(:,2), cyPix(c,1) - cyPix(:,2)) < radHueco);
    end

    disponible = valida(:,1) & valida(:,2) & ~fuera(:,1) & ~fuera(:,2) & ~enBase;

    %Acumulación de detecciones y características por fotograma
    ok = valida & ~fuera;
    nAmb     = nAmb + (nDet > 1);
    nFueraAc = nFueraAc + (valida & fuera);
    nOk(ok)  = nOk(ok) + 1;
    dX = Xmm(ok) - muX(ok);   muX(ok) = muX(ok) + dX ./ nOk(ok);   m2X(ok) = m2X(ok) + dX .* (Xmm(ok) - muX(ok));
    dY = Ymm(ok) - muY(ok);   muY(ok) = muY(ok) + dY ./ nOk(ok);   m2Y(ok) = m2Y(ok) + dY .* (Ymm(ok) - muY(ok));
    %Acumulación de orientaciones considerando la simetría
    vo   = ok & orientValida;
    fase = kClase .* angRob;
    nAng(vo)  = nAng(vo) + 1;
    sumC(vo)  = sumC(vo) + cosd(fase(vo));
    sumS(vo)  = sumS(vo) + sind(fase(vo));
    nDisp   = nDisp + disponible;
    nEnBase = nEnBase + enBase;

    %Finalización del ciclo de captura
    terminaCiclo = toc(tCiclo) >= duracionCiclo;
end

%Consolidación del ciclo de visión
tReal = toc(tCiclo);
idCiclo = ts_tiempo_unix();      
N = nFrame;

%Cálculo de frecuencias, promedios y desviaciones de posición
frec  = nOk / N;
meanX = muX;   meanX(nOk == 0) = NaN;
meanY = muY;   meanY(nOk == 0) = NaN;
desvX = sqrt(m2X ./ max(nOk - 1, 1));   desvX(nOk < 2) = NaN;
desvY = sqrt(m2Y ./ max(nOk - 1, 1));   desvY(nOk < 2) = NaN;

%Cálculo de la orientación promedio y su desviación
kSeg    = max(kClase, 1);
R       = min(hypot(sumC, sumS) ./ max(nAng, 1), 1);
angMed  = mod(atan2d(sumS, sumC) ./ kSeg, 360 ./ kSeg);
desvAng = rad2deg(sqrt(-2 * log(max(R, eps)))) ./ kSeg;
angMed(nAng == 0) = NaN;   desvAng(nAng == 0) = NaN;   R(nAng == 0) = NaN;

%Validación de la confiabilidad de las detecciones
requiere     = kClase > 0;
fiable       = (frec >= frecMin) & (desvX <= desvMaxMm) & (desvY <= desvMaxMm);
orientFiable = (nAng ./ max(nOk, 1) >= frecMin) & (desvAng <= desvMaxAng);
oriOK        = ~requiere | orientFiable;

%Selección de parejas candidatas
frecDisp   = nDisp / N;
frecEnBase = nEnBase / N;
candidata  = fiable(:,1) & fiable(:,2) & (frecDisp >= frecMin) & ...
             (frecEnBase <= frecEnBaseMax) & oriOK(:,1) & oriOK(:,2);
%Determinación del motivo de aceptación o rechazo
motivoCod = zeros(7, 1);          % 1 candidata | 2..6 ver textoMotivo (codigo numerico en lugar de celdas de texto)
for c = 1:7
    if candidata(c)
        motivoCod(c) = 1;
    elseif ~fiable(c,1)
        motivoCod(c) = 2;
    elseif ~fiable(c,2)
        motivoCod(c) = 3;
    elseif frecEnBase(c) > frecEnBaseMax
        motivoCod(c) = 4;
    elseif frecDisp(c) < frecMin
        motivoCod(c) = 5;
    else
        motivoCod(c) = 6;
    end
end

%Organización de resultados del ciclo
res = struct();
res.ciclo       = 1;
res.fotogramas  = N;
res.duracion_s  = tReal;
res.clase       = (1:7)';
res.pieza = struct('X', meanX(:,1), 'Y', meanY(:,1), 'desvX', desvX(:,1), 'desvY', desvY(:,1), ...
                   'ang', angMed(:,1), 'desvAng', desvAng(:,1), 'estabAng', R(:,1), ...
                   'frec', frec(:,1), 'fiable', fiable(:,1), 'orientFiable', oriOK(:,1));
res.hueco = struct('X', meanX(:,2), 'Y', meanY(:,2), 'desvX', desvX(:,2), 'desvY', desvY(:,2), ...
                   'ang', angMed(:,2), 'desvAng', desvAng(:,2), 'estabAng', R(:,2), ...
                   'frec', frec(:,2), 'fiable', fiable(:,2), 'orientFiable', oriOK(:,2));
res.frecDisp    = frecDisp;
res.frecEnBase  = frecEnBase;
res.candidata   = candidata;
res.motivo      = motivoCod;
res.nAmb        = nAmb;
res.nFueraAc    = nFueraAc;
res.calibValida = calibValida;

%Obtención de coordenadas y orientaciones para el robot
datosRobot = [res.clase(candidata), ...
              meanX(candidata,1), meanY(candidata,1), angMed(candidata,1), ...
              meanX(candidata,2), meanY(candidata,2), angMed(candidata,2)];

%Visualización de resultados del ciclo
fprintf('Fotogramas procesados: %d | duracion del ciclo: %.2f s\n', int32(N), tReal);
fprintf('Piezas detectadas: %d | Huecos detectados: %d (al menos una deteccion valida en el ciclo)\n', ...
        int32(nnz(nOk(:,1) > 0)), int32(nnz(nOk(:,2) > 0)));
for ic = 1:2
    if ic == 1
        fprintf('--- PIEZAS ---\n');
    else
        fprintf('--- HUECOS ---\n');
    end
    for c = 1:7
        if nOk(c,ic) > 0
            fprintf('%s: frec %.2f | X %.1f mm | Y %.1f mm | ang %.1f deg | desv %.2f / %.2f mm\n', ...
                    nombreFigura(c), frec(c,ic), meanX(c,ic), meanY(c,ic), angMed(c,ic), desvX(c,ic), desvY(c,ic));
        end
    end
end
%Visualización de parejas y motivos de rechazo
fprintf('--- PARES ---\n');
for c = 1:7
    if nOk(c,1) > 0 || nOk(c,2) > 0
        fprintf('%s: %s\n', nombreFigura(c), textoMotivo(motivoCod(c)));
    end
end
%Visualización de coordenadas de las parejas disponibles
fprintf('%-3s %-17s %9s %9s %9s %9s %9s %9s\n', 'ID', 'Figura', 'Xp(mm)', 'Yp(mm)', 'Ap(deg)', 'Xh(mm)', 'Yh(mm)', 'Ah(deg)');
for j = 1:size(datosRobot, 1)
    fprintf('%-3d %-17s %9.1f %9.1f %9.1f %9.1f %9.1f %9.1f\n', int32(datosRobot(j,1)), nombreFigura(datosRobot(j,1)), ...
            datosRobot(j,2), datosRobot(j,3), datosRobot(j,4), datosRobot(j,5), datosRobot(j,6), datosRobot(j,7));
end
if isempty(datosRobot)
    fprintf('Sin pares disponibles: no se generan coordenadas.\n');
end

%Selección de una pareja para publicar en ThingSpeak
fila = [-1 NaN NaN NaN NaN NaN NaN];
if size(datosRobot, 1) > 0
    for kk = 1:7
        fila(kk) = datosRobot(1, kk);              % indices escalares: fila queda 1x7 fija
    end
    fprintf('Pareja a publicar: %s | pieza (%.1f, %.1f, %.1f) | hueco (%.1f, %.1f, %.1f)\n', ...
            nombreFigura(fila(1)), fila(2), fila(3), fila(4), fila(5), fila(6), fila(7));
else
    fprintf('Se publica clase = -1 (sin parejas), sin coordenadas.\n');
end
%Publicación y validación del envío a ThingSpeak
codigoTS = ts_publicar_pi(fila, idCiclo);
if codigoTS == 0
    fprintf('ThingSpeak: publicacion confirmada con entry_id valido.\n');
else
    fprintf('ThingSpeak: NO se confirmo la publicacion (codigo %d). No se reutilizan datos anteriores.\n', codigoTS);
end
end

function nombre = nombreFigura(clase)
%Asignación del nombre de la figura según su clase
switch clase
    case 1
        nombre = 'Circulo';
    case 2
        nombre = 'Triangulo';
    case 3
        nombre = 'Cuadrado';
    case 4
        nombre = 'Pentagono';
    case 5
        nombre = 'Hexagono';
    case 6
        nombre = 'Estrella 4 picos';
    case 7
        nombre = 'Estrella 6 picos';
    otherwise
        nombre = 'Sin clase';
end
end

function texto = textoMotivo(cod)
%Asignación del motivo de aceptación o rechazo
switch cod
    case 1
        texto = 'CANDIDATA';
    case 2
        texto = 'pieza no confiable';
    case 3
        texto = 'hueco no confiable (no implica ocupado)';
    case 4
        texto = 'pieza posiblemente en la base';
    case 5
        texto = 'pieza y hueco no detectados juntos';
    otherwise
        texto = 'orientacion no confiable';
end
end