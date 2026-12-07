-- CASO 1 Bonificación de Trabajadores

-- Limpiamos la tabla primero por si ya tenía datos de pruebas anteriores y confirmamos
DELETE FROM detalle_bonificaciones_trabajador;
COMMIT;

-- Creamos los sinónimos privados para no llamar directo a las tablas reales
CREATE OR REPLACE SYNONYM syn_trabajador FOR trabajador;
CREATE OR REPLACE SYNONYM syn_bono_antiguedad FOR bono_antiguedad;
CREATE OR REPLACE SYNONYM syn_tickets_concierto FOR tickets_concierto;

-- Insertamos los resultados de la simulación en la tabla de detalle
INSERT INTO detalle_bonificaciones_trabajador (
    num,
    rut,
    nombre_trabajador,
    sueldo_base,
    num_ticket,
    direccion,
    sistema_salud,
    monto,
    bonif_x_ticket,
    simulacion_x_ticket,
    simulacion_antiguedad
)
SELECT
    -- Usamos la secuencia acá afuera porque Oracle no deja poner NEXTVAL junto con un ORDER BY
    seq_det_bonif.NEXTVAL AS num,
    rut,
    nombre_trabajador,
    sueldo_base,
    num_ticket,
    direccion,
    sistema_salud,
    monto,
    bonif_x_ticket,
    simulacion_x_ticket,
    simulacion_antiguedad
FROM (
    SELECT
        -- Juntamos el rut con su dígito verificador
        t.numrut || '-' || t.dvrut AS rut,
        -- Armamos el nombre completo dejando la primera letra de cada palabra en mayúscula
        INITCAP(t.nombre) || ' ' || INITCAP(t.appaterno) || ' ' || INITCAP(t.apmaterno) AS nombre_trabajador,
        -- Redondeamos el sueldo base y le damos formato plata ($1.000.000)
        TO_CHAR(ROUND(t.sueldo_base), 'FM$999G999G999') AS sueldo_base,
        -- Si el trabajador no vendió tickets (es nulo), mostramos 'No hay info'
        NVL(TO_CHAR(tc.nro_ticket), 'No hay info') AS num_ticket,
        t.direccion AS direccion,
        i.nombre_isapre AS sistema_salud,
        -- Si no tiene monto de ticket lo dejamos en 0 y le damos formato peso
        TO_CHAR(ROUND(NVL(tc.monto_ticket, 0)), 'FM$999G999G999') AS monto,
        -- Calculamos el bono según cuánto salió el ticket: hasta 50 mil es 0, entre 50 y 100 mil es 5%, y más de 100 mil es 7%
        TO_CHAR(
            CASE
                WHEN tc.monto_ticket IS NULL OR tc.monto_ticket <= 50000 THEN 0
                WHEN tc.monto_ticket > 50000 AND tc.monto_ticket <= 100000 THEN ROUND(tc.monto_ticket * 0.05)
                ELSE ROUND(tc.monto_ticket * 0.07)
            END,
            'FM$999G999G999'
        ) AS bonif_x_ticket,
        -- Sumamos el sueldo base más el bono del ticket calculado arriba
        TO_CHAR(
            ROUND(t.sueldo_base) +
            CASE
                WHEN tc.monto_ticket IS NULL OR tc.monto_ticket <= 50000 THEN 0
                WHEN tc.monto_ticket > 50000 AND tc.monto_ticket <= 100000 THEN ROUND(tc.monto_ticket * 0.05)
                ELSE ROUND(tc.monto_ticket * 0.07)
            END,
            'FM$999G999G999'
        ) AS simulacion_x_ticket,
        -- Calculamos el aumento por antigüedad multiplicando el sueldo por el porcentaje de la tabla bono_antiguedad
        TO_CHAR(
            ROUND(t.sueldo_base * (1 + NVL(ba.porcentaje, 0))),
            'FM$999G999G999'
        ) AS simulacion_antiguedad
    FROM syn_trabajador t
    -- Unimos con isapre para sacar el nombre del plan y su porcentaje de descuento
    JOIN isapre i
        ON i.cod_isapre = t.cod_isapre
    -- Usamos LEFT JOIN con tickets para que salgan todos los trabajadores aunque no hayan vendido nada
    LEFT JOIN syn_tickets_concierto tc
        ON tc.numrut_t = t.numrut
    -- Hacemos NonEquiJoin calculando los años de antigüedad con MONTHS_BETWEEN y SYSDATE (sin fechas fijas)
    LEFT JOIN syn_bono_antiguedad ba
        ON TRUNC(MONTHS_BETWEEN(SYSDATE, t.fecing) / 12) BETWEEN ba.limite_inferior AND ba.limite_superior
    -- Filtramos solo los que tienen descuento de salud mayor al 4% y menos de 50 años de edad
    WHERE i.porc_descto_isapre > 4
      AND TRUNC(MONTHS_BETWEEN(SYSDATE, t.fecnac) / 12) < 50
    -- Ordenamos por monto de ticket de mayor a menor y después por nombre alfabéticamente
    ORDER BY
        NVL(tc.monto_ticket, 0) DESC,
        nombre_trabajador ASC
);

-- Guardamos los datos insertados en la tabla
COMMIT;

-- Revisamos cómo quedaron los datos guardados en la tabla
SELECT *
FROM detalle_bonificaciones_trabajador
ORDER BY monto DESC, nombre_trabajador ASC;

-- CASO 2 Vistas

-- Creamos los 2 sinónimos privados para este segundo caso
CREATE OR REPLACE SYNONYM syn_asignacion_familiar FOR asignacion_familiar;
CREATE OR REPLACE SYNONYM syn_bono_escolar FOR bono_escolar;

-- Creamos la vista v_aumentos_estudios con la simulación de sueldo según escolaridad
CREATE OR REPLACE VIEW v_aumentos_estudios AS
SELECT
    -- Formateamos el rut con puntos de miles
    TO_CHAR(t.numrut, 'FM99G999G999') AS rut_trabajador,
    -- Nombre completo con mayúscula inicial
    INITCAP(t.nombre) || ' ' || INITCAP (t.appaterno) || ' ' || INITCAP (t.apmaterno) AS trabajador,
    -- Nivel de estudios en mayúsculas
    UPPER(be.descrip) AS descrip,
    -- Porcentaje del bono rellenado con ceros a la izquierda (7 dígitos)
    TO_CHAR(be.porc_bono, '0000000') AS pct_estudios,
    -- Sueldo actual redondeado a entero
    ROUND(t.sueldo_base) AS sueldo_actual,
    -- Calculamos cuánto sería el aumento según el porcentaje de estudios
    ROUND(t.sueldo_base * (be.porc_bono / 100)) AS aumento,
    -- Sumamos el sueldo base más el aumento y lo dejamos formateado
    TO_CHAR(
        ROUND(t.sueldo_base + (t.sueldo_base * (be.porc_bono / 100))),
        'FM999G999G999'
    ) AS sueldo_aumentado
FROM trabajador t
-- Unimos con tipo_trabajador para saber quiénes son cajeros
JOIN tipo_trabajador tt
    ON tt.id_categoria = t.id_categoria_t
-- Unimos con bono_escolar usando el sinónimo para traer el porcentaje por estudios
JOIN syn_bono_escolar be
    ON be.id_escolar = t.id_escolaridad_t
-- Filtramos a los que son CAJERO o a los que tienen 1 o 2 cargas familiares (contadas en la subconsulta)
WHERE UPPER(TRIM(tt.desc_categoria)) = 'CAJERO'
   OR t.numrut IN (
       SELECT af.numrut_t
       FROM syn_asignacion_familiar af
       GROUP BY af.numrut_t
       HAVING COUNT(*) IN (1, 2)
   )
-- Ordenamos por porcentaje de bono y nombre de forma ascendente
ORDER BY
    be.porc_bono ASC,
    trabajador ASC;

-- Consultamos la vista para verificar los datos ordenados por la columna 4 y la 1
SELECT *
FROM v_aumentos_estudios
ORDER BY 4, 1;

-- Creacion de indices para optimizar consultas

-- Índice normal (B-Tree) para buscar rápido por apellido materno directo y evitar Full Scan
CREATE INDEX idx_trabajador_apm
ON trabajador (apmaterno);

-- Índice basado en función para que también use índice cuando se filtra con UPPER(apmaterno)
CREATE INDEX idx_trabajador_apm_2
ON trabajador (UPPER(apmaterno));

-- Consultas de verificación de plan de ejecución

-- Consulta 1: filtra por apellido materno exacto usa idx_trabajador_apm
SELECT numrut, fecnac, t.nombre, appaterno, t.apmaterno
FROM trabajador t
JOIN isapre i
    ON (i.cod_isapre = t.cod_isapre)
WHERE t.apmaterno = 'CASTILLO'
ORDER BY 3;

-- Consulta 2: filtra aplicando UPPER al apellido materno usa idx_trabajador_apm_2
SELECT numrut, fecnac, t.nombre, appaterno, t.apmaterno
FROM trabajador t
JOIN isapre i
    ON (i.cod_isapre = t.cod_isapre)
WHERE UPPER(t.apmaterno) = 'CASTILLO'
ORDER BY 3;