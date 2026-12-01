%Función auxiliar para el cálculo de la solidez
function [solidez, areaConvexa] = solidez_convexa(fx, fy, area)

    %Obtención de los puntos medios de los bordes de cada píxel
    px = [fx; fx; fx + 0.5; fx - 0.5];
    py = [fy + 0.5; fy - 0.5; fy; fy];

    %Delimitación del área de procesamiento de la figura
    x0 = min(fx) - 1;
    y0 = min(fy) - 1;
    ancho = max(fx) - x0;
    alto = max(fy) - y0;

    %Obtención de la envolvente convexa y su área
    k = convhull(px - x0, py - y0);
    mascara = poly2mask(px(k) - x0, py(k) - y0, alto, ancho);
    areaConvexa = nnz(mascara);

    %Cálculo de la solidez
    if areaConvexa > 0
        solidez = area / areaConvexa;
    else
        solidez = 1;
    end
end