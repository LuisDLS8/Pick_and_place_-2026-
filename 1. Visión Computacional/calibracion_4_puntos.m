%Código de calibración de la cámara mediante cuatro puntos
clear; clc; close all;

%Parámetros de la cámara
indiceCamara = 1;
resCamara = '640x480';
cuadrosDescarte = 5;
nCuadrosCal = 10;

%Declaración de la región de interés
roi = [0.052 0.39;
       0.731 0.39;
       0.731 0.811;
       0.06 0.811];

%Coordenadas físicas de los puntos de calibración
puntosRobot = [
    193.6  -229.7;
    190.4   202.9;
    366.3   203.5;
    369.6  -224.6
];

zRobot = [-5.8; -5.8; -5.8; -5.8];

%Parámetros de detección de los cuadrados negros
hsvNegroMin = [0 0 0];
hsvNegroMax = [1 1 0.25];

areaCuadro = [120 900];
extentMin = 0.60;
aspectoMax = 1.5;
desvMaxCalPx = 1.0;

%Delimitación de las zonas de búsqueda [xmin xmax ymin ymax]
zonasCal = [
    0.05 0.23 0.39 0.52;   % P1
    0.56 0.74 0.39 0.52;   % P2
    0.56 0.74 0.68 0.82;   % P3
    0.05 0.23 0.68 0.82    % P4
];

elemento = true(3,3);

%Inicialización de la cámara y validación de resolución
if isempty(webcamlist)
    error('No se encontro ninguna camara.');
end

cam = webcam(indiceCamara);

if ~any(strcmp(cam.AvailableResolutions, resCamara))
    clear cam;
    error('La resolucion solicitada no esta disponible.');
end

cam.Resolution = resCamara;

for i = 1:cuadrosDescarte
    snapshot(cam);
end

frame = snapshot(cam);
[alto, ancho, ~] = size(frame);
resolucion = [ancho alto];

if ~isequal(resolucion, [640 480])
    clear cam;
    error('Resolucion incorrecta.');
end

%Generación de la máscara de la región de interés
roiX = roi(:,1) * ancho;
roiY = roi(:,2) * alto;
mascaraROI = poly2mask(roiX, roiY, alto, ancho);

%Captura de imágenes para la calibración
ptsCal = zeros(4, 2, nCuadrosCal);

for ical = 1:nCuadrosCal
    frame = snapshot(cam);

    %Procesamiento HSV de la imagen
    hsv = rgb2hsv(frame);
    H = hsv(:,:,1);
    S = hsv(:,:,2);
    V = hsv(:,:,3);

    %Segmentación y limpieza de la máscara negra
    mascaraNegra = H >= hsvNegroMin(1) & H <= hsvNegroMax(1) & ...
                   S >= hsvNegroMin(2) & S <= hsvNegroMax(2) & ...
                   V >= hsvNegroMin(3) & V <= hsvNegroMax(3) & ...
                   mascaraROI;

    mascaraNegra = imopen(mascaraNegra, elemento);
    mascaraNegra = imclose(mascaraNegra, elemento);
    mascaraNegra = mascaraNegra & mascaraROI;

    %Identificación de regiones y obtención de características
    L = bwlabel(mascaraNegra, 8);
    st = regionprops(L, 'Area', 'Centroid', 'BoundingBox', 'Extent');

    areas = [st.Area]';
    ext = [st.Extent]';
    bb = reshape([st.BoundingBox], 4, [])';
    cen = reshape([st.Centroid], 2, [])';

    aspecto = bb(:,3) ./ bb(:,4);

    %Filtrado de regiones por área y forma
    validas = areas >= areaCuadro(1) & ...
              areas <= areaCuadro(2) & ...
              ext >= extentMin & ...
              aspecto >= 1/aspectoMax & ...
              aspecto <= aspectoMax;

    %Eliminación de regiones en los límites de la ROI
    interiorROI = imerode(padarray(mascaraROI, [1 1], false), true(3));
    interiorROI = interiorROI(2:end-1, 2:end-1);

    for j = 1:numel(st)
        if any(any(L == j & ~interiorROI))
            validas(j) = false;
        end
    end

    %Identificación de los cuatro cuadrados por su posición
    P = zeros(4,2);

    for p = 1:4
        dentro = cen(:,1) >= zonasCal(p,1)*ancho & ...
                 cen(:,1) <= zonasCal(p,2)*ancho & ...
                 cen(:,2) >= zonasCal(p,3)*alto & ...
                 cen(:,2) <= zonasCal(p,4)*alto;

        idx = find(validas & dentro);

        %Validación de una sola referencia por zona
        if numel(idx) ~= 1
            figure('Name', 'Error de calibracion');

            subplot(1,2,1);
            imshow(frame);
            hold on;

            plot([roiX; roiX(1)], [roiY; roiY(1)], ...
                 'y-', 'LineWidth', 2);

            plot(cen(validas,1), cen(validas,2), ...
                 'r+', 'MarkerSize', 12);

            title('Referencias candidatas');
            hold off;

            subplot(1,2,2);
            imshow(mascaraNegra);
            title('Mascara negra dentro de la ROI');

            clear cam;

            error(['Cuadro %d: P%d tiene %d candidatos. ' ...
                   'Se esperaba exactamente uno.'], ...
                   ical, p, numel(idx));
        end

        P(p,:) = cen(idx,:);
    end

    %Almacenamiento de los centroides por fotograma
    ptsCal(:,:,ical) = P;
end

clear cam;

%Obtención de centroides promedio y validación de estabilidad
puntosPixeles = mean(ptsCal, 3);
desvPx = std(ptsCal, 0, 3);

if max(desvPx(:)) > desvMaxCalPx
    error('Los centroides de calibracion son inestables.');
end

%Validación de la geometría de los cuatro puntos
e = puntosPixeles([2 3 4 1],:) - puntosPixeles;
eSig = e([2 3 4 1],:);
cruz = e(:,1).*eSig(:,2) - e(:,2).*eSig(:,1);

if any(cruz <= 0) || ...
        polyarea(puntosPixeles(:,1), puntosPixeles(:,2)) < 0.05*ancho*alto
    error('Geometria incorrecta de los cuatro puntos.');
end

%Construcción del sistema de ecuaciones para la homografía
A = zeros(8,8);
b = zeros(8,1);

for i = 1:4
    x = puntosPixeles(i,1);
    y = puntosPixeles(i,2);

    X = puntosRobot(i,1);
    Y = puntosRobot(i,2);

    A(2*i-1,:) = [x y 1 0 0 0 -x*X -y*X];
    A(2*i,:) = [0 0 0 x y 1 -x*Y -y*Y];

    b(2*i-1) = X;
    b(2*i) = Y;
end

%Cálculo de la matriz de homografía
if rcond(A) < 1e-10
    error('Sistema de homografia mal condicionado.');
end

h = A\b;

Hom = [
    h(1) h(2) h(3);
    h(4) h(5) h(6);
    h(7) h(8) 1
];

%Validación de la transformación de coordenadas
q = Hom * [puntosPixeles'; ones(1,4)];

if any(q(3,:) <= 0) || any(~isfinite(Hom(:)))
    error('Homografia no valida.');
end

puntosCalculados = (q(1:2,:) ./ q(3,:))';
errorMm = vecnorm(puntosCalculados - puntosRobot, 2, 2);

if any(~isfinite(errorMm)) || max(errorMm) > 1e-6
    error('Error numerico en la homografia.');
end

%Visualización de los puntos de calibración y la ROI
figure('Name', 'Calibracion de cuatro puntos');

subplot(1,2,1);
imshow(frame);
hold on;

plot([roiX; roiX(1)], [roiY; roiY(1)], ...
     'y-', 'LineWidth', 2);

plot(puntosPixeles(:,1), puntosPixeles(:,2), ...
     'r+', 'MarkerSize', 15, 'LineWidth', 2);

for i = 1:4
    text(puntosPixeles(i,1)+8, puntosPixeles(i,2)-8, ...
         sprintf('P%d',i), 'Color','r', ...
         'FontSize',12, 'FontWeight','bold');
end

title('Referencias dentro de la ROI');
hold off;

subplot(1,2,2);
imshow(mascaraNegra);
title('Mascara negra filtrada');

%Generación de la tabla de coordenadas de calibración
Punto = {'P1'; 'P2'; 'P3'; 'P4'};

tablaCal = table(Punto, ...
    puntosPixeles(:,1), puntosPixeles(:,2), ...
    puntosRobot(:,1), puntosRobot(:,2), zRobot, ...
    'VariableNames', {'Punto','x_px','y_px','X_mm','Y_mm','Z_mm'});

disp(tablaCal);

%Generación y almacenamiento de los archivos de calibración
archivoPuntos = 'calibracion_4_puntos.csv';
archivoParams = 'calibracion_params.mat';

carpetaCal = fullfile(fileparts(mfilename('fullpath')));

if ~isfolder(carpetaCal)
    mkdir(carpetaCal);
end

writetable(tablaCal, fullfile(carpetaCal, archivoPuntos));

save(fullfile(carpetaCal, archivoParams), ...
    'Hom', 'resolucion', 'archivoPuntos', ...
    'puntosPixeles', 'puntosRobot', 'zRobot');

%Visualización de resultados de la calibración
disp('Matriz de homografia:');
disp(Hom);

fprintf('\nCalibracion realizada correctamente.\n');
fprintf('Desviacion maxima: %.3f px\n', max(desvPx(:)));
fprintf('Error numerico maximo: %.8f mm\n', max(errorMm));

fprintf('\nArchivos generados:\n');
fprintf('%s\n', fullfile(carpetaCal, archivoPuntos));
fprintf('%s\n', fullfile(carpetaCal, archivoParams));