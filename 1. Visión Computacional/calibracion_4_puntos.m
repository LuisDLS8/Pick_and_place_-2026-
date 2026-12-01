
clear; clc; close all;

%% 1. Parametros de la camara

indiceCamara = 1;
resCamara = '640x480';
cuadrosDescarte = 5;
nCuadrosCal = 10;

%% 2. Region de interes (ROI)

roi = [0.052 0.39;
    0.731 0.39;
    0.731 0.811;
    0.06 0.811];

%% 3. Coordenadas fisicas del robot

puntosRobot = [
    193.6  -229.7;
    190.4   202.9;
    366.3   203.5;
    369.6  -224.6
];

zRobot = [-5.8; -5.8; -5.8; -5.8];

%% 4. Parametros de deteccion del negro

hsvNegroMin = [0 0 0];
hsvNegroMax = [1 1 0.25];

areaCuadro = [120 900];
extentMin = 0.60;
aspectoMax = 1.5;
desvMaxCalPx = 1.0;

% Zonas aproximadas de busqueda
% [xmin xmax ymin ymax]

zonasCal = [
    0.05 0.23 0.39 0.52;   % P1
    0.56 0.74 0.39 0.52;   % P2
    0.56 0.74 0.68 0.82;   % P3
    0.05 0.23 0.68 0.82    % P4
];

elemento = true(3,3);

%% 5. Inicializacion de la camara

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

%% 6. Generar mascara de la ROI

roiX = roi(:,1) * ancho;
roiY = roi(:,2) * alto;

mascaraROI = poly2mask(roiX, roiY, alto, ancho);

%% 7. Deteccion de los cuatro cuadrados negros

ptsCal = zeros(4, 2, nCuadrosCal);

for ical = 1:nCuadrosCal

    frame = snapshot(cam);

    hsv = rgb2hsv(frame);

    H = hsv(:,:,1);
    S = hsv(:,:,2);
    V = hsv(:,:,3);

    % Segmentar el negro solamente dentro de la ROI

    mascaraNegra = ...
        H >= hsvNegroMin(1) & H <= hsvNegroMax(1) & ...
        S >= hsvNegroMin(2) & S <= hsvNegroMax(2) & ...
        V >= hsvNegroMin(3) & V <= hsvNegroMax(3) & ...
        mascaraROI;

    % Limpieza de la mascara

    mascaraNegra = imopen(mascaraNegra, elemento);
    mascaraNegra = imclose(mascaraNegra, elemento);

    % Garantizar que no existan pixeles fuera de la ROI

    mascaraNegra = mascaraNegra & mascaraROI;

    %% Obtener regiones

    L = bwlabel(mascaraNegra, 8);

    st = regionprops(L, ...
        'Area', 'Centroid', 'BoundingBox', 'Extent');

    areas = [st.Area]';
    ext = [st.Extent]';

    bb = reshape([st.BoundingBox], 4, [])';
    cen = reshape([st.Centroid], 2, [])';

    aspecto = bb(:,3) ./ bb(:,4);

    % Filtrar por area y forma

    validas = ...
        areas >= areaCuadro(1) & ...
        areas <= areaCuadro(2) & ...
        ext >= extentMin & ...
        aspecto >= 1/aspectoMax & ...
        aspecto <= aspectoMax;

    % Descartar regiones cortadas por el limite de la ROI

    interiorROI = imerode( ...
        padarray(mascaraROI, [1 1], false), true(3));

    interiorROI = interiorROI(2:end-1, 2:end-1);

    for j = 1:numel(st)

        if any(any(L == j & ~interiorROI))
            validas(j) = false;
        end

    end

    %% Identificar cada cuadrado por su posicion

    P = zeros(4,2);

    for p = 1:4

        dentro = ...
            cen(:,1) >= zonasCal(p,1)*ancho & ...
            cen(:,1) <= zonasCal(p,2)*ancho & ...
            cen(:,2) >= zonasCal(p,3)*alto & ...
            cen(:,2) <= zonasCal(p,4)*alto;

        idx = find(validas & dentro);

        if numel(idx) ~= 1

            % Mostrar diagnostico

            figure('Name', 'Error de calibracion');

            subplot(1,2,1);

            imshow(frame);
            hold on;

            plot([roiX; roiX(1)], ...
                 [roiY; roiY(1)], ...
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

    % Guardar centroides del cuadro actual

    ptsCal(:,:,ical) = P;

end

% Liberar la camara

clear cam;

%% 8. Promediar los centroides

puntosPixeles = mean(ptsCal, 3);

desvPx = std(ptsCal, 0, 3);

if max(desvPx(:)) > desvMaxCalPx
    error('Los centroides de calibracion son inestables.');
end

%% 9. Validar geometria de los cuatro puntos

e = puntosPixeles([2 3 4 1],:) - puntosPixeles;

eSig = e([2 3 4 1],:);

cruz = e(:,1).*eSig(:,2) - e(:,2).*eSig(:,1);

if any(cruz <= 0) || ...
        polyarea(puntosPixeles(:,1), ...
                 puntosPixeles(:,2)) < 0.05*ancho*alto

    error('Geometria incorrecta de los cuatro puntos.');

end

%% 10. Calcular la homografia

A = zeros(8,8);
b = zeros(8,1);

for i = 1:4

    x = puntosPixeles(i,1);
    y = puntosPixeles(i,2);

    X = puntosRobot(i,1);
    Y = puntosRobot(i,2);

    A(2*i-1,:) = [
        x y 1 0 0 0 -x*X -y*X
    ];

    A(2*i,:) = [
        0 0 0 x y 1 -x*Y -y*Y
    ];

    b(2*i-1) = X;
    b(2*i) = Y;

end

if rcond(A) < 1e-10
    error('Sistema de homografia mal condicionado.');
end

h = A\b;

Hom = [
    h(1) h(2) h(3);
    h(4) h(5) h(6);
    h(7) h(8) 1
];

%% 11. Comprobar la homografia

q = Hom * [puntosPixeles'; ones(1,4)];

if any(q(3,:) <= 0) || any(~isfinite(Hom(:)))
    error('Homografia no valida.');
end

puntosCalculados = (q(1:2,:) ./ q(3,:))';

errorMm = vecnorm(puntosCalculados - puntosRobot, 2, 2);

if any(~isfinite(errorMm)) || max(errorMm) > 1e-6
    error('Error numerico en la homografia.');
end

%% 12. Mostrar los puntos detectados y la ROI

figure('Name', 'Calibracion de cuatro puntos');

subplot(1,2,1);

imshow(frame);
hold on;

% Dibujar la ROI

plot([roiX; roiX(1)], ...
     [roiY; roiY(1)], ...
     'y-', 'LineWidth', 2);

% Dibujar los centroides detectados

plot(puntosPixeles(:,1), puntosPixeles(:,2), ...
    'r+', 'MarkerSize', 15, 'LineWidth', 2);

for i = 1:4

    text(puntosPixeles(i,1)+8, ...
         puntosPixeles(i,2)-8, ...
         sprintf('P%d',i), ...
         'Color','r', ...
         'FontSize',12, ...
         'FontWeight','bold');

end

title('Referencias dentro de la ROI');

hold off;

subplot(1,2,2);

imshow(mascaraNegra);

title('Mascara negra filtrada');

%% 13. Generar tabla de calibracion

Punto = {'P1'; 'P2'; 'P3'; 'P4'};

tablaCal = table( ...
    Punto, ...
    puntosPixeles(:,1), ...
    puntosPixeles(:,2), ...
    puntosRobot(:,1), ...
    puntosRobot(:,2), ...
    zRobot, ...
    'VariableNames', ...
    {'Punto','x_px','y_px','X_mm','Y_mm','Z_mm'});

disp(tablaCal);

%% 14. Guardar archivos de calibracion

archivoPuntos = 'calibracion_4_puntos.csv';

archivoParams = 'calibracion_params.mat';

carpetaCal = fullfile( ...
    fileparts(mfilename('fullpath')));

if ~isfolder(carpetaCal)
    mkdir(carpetaCal);
end

writetable(tablaCal, ...
    fullfile(carpetaCal, archivoPuntos));

save(fullfile(carpetaCal, archivoParams), ...
    'Hom', ...
    'resolucion', ...
    'archivoPuntos', ...
    'puntosPixeles', ...
    'puntosRobot', ...
    'zRobot');

%% 15. Resultados

disp('Matriz de homografia:');
disp(Hom);

fprintf('\nCalibracion realizada correctamente.\n');

fprintf('Desviacion maxima: %.3f px\n', ...
    max(desvPx(:)));

fprintf('Error numerico maximo: %.8f mm\n', ...
    max(errorMm));

fprintf('\nArchivos generados:\n');

fprintf('%s\n', fullfile(carpetaCal, archivoPuntos));
fprintf('%s\n', fullfile(carpetaCal, archivoParams));
