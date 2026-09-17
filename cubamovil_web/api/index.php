<?php
/**
 * TaxiXpress — proxy hacia el backend Node (127.0.0.1:3000).
 * Permite usar el dominio con HTTPS aunque solo estén abiertos los puertos 80/443.
 * No soporta WebSockets: las apps usan sondeo HTTP.
 */
$BACKEND = 'http://127.0.0.1:3000';

$ruta = isset($_GET['__ruta']) ? $_GET['__ruta'] : '';
$ruta = '/' . ltrim($ruta, '/');

$qs = $_GET;
unset($qs['__ruta']);
$query = http_build_query($qs);
$target = $BACKEND . $ruta . ($query !== '' ? ('?' . $query) : '');

$method = $_SERVER['REQUEST_METHOD'];
$contentType = isset($_SERVER['CONTENT_TYPE']) ? $_SERVER['CONTENT_TYPE'] : '';

$headers = [];
if (function_exists('getallheaders')) {
    foreach (getallheaders() as $k => $v) {
        $lk = strtolower($k);
        if (in_array($lk, ['authorization', 'content-type', 'x-admin'], true)) {
            $headers[] = $k . ': ' . $v;
        }
    }
}
// IP real del visitante (para el limitador de intentos del backend).
if (!empty($_SERVER['REMOTE_ADDR'])) {
    $headers[] = 'X-Real-IP: ' . $_SERVER['REMOTE_ADDR'];
}

$ch = curl_init($target);
curl_setopt($ch, CURLOPT_RETURNTRANSFER, true);
curl_setopt($ch, CURLOPT_CUSTOMREQUEST, $method);
curl_setopt($ch, CURLOPT_FOLLOWLOCATION, false);
curl_setopt($ch, CURLOPT_TIMEOUT, 30);
curl_setopt($ch, CURLOPT_CONNECTTIMEOUT, 5);

if (in_array($method, ['POST', 'PUT', 'PATCH', 'DELETE'], true)) {
    if (stripos($contentType, 'multipart/form-data') !== false) {
        $post = $_POST;
        foreach ($_FILES as $campo => $archivo) {
            if (is_array($archivo['tmp_name'])) {
                foreach ($archivo['tmp_name'] as $i => $tmp) {
                    if (is_uploaded_file($tmp)) {
                        $post[$campo . '[' . $i . ']'] =
                            new CURLFile($tmp, $archivo['type'][$i], $archivo['name'][$i]);
                    }
                }
            } else {
                if (is_uploaded_file($archivo['tmp_name'])) {
                    $post[$campo] = new CURLFile($archivo['tmp_name'], $archivo['type'], $archivo['name']);
                }
            }
        }
        curl_setopt($ch, CURLOPT_POSTFIELDS, $post);
        // Quitar content-type para que curl ponga el boundary correcto
        $headers = array_values(array_filter($headers, function ($h) {
            return stripos($h, 'content-type:') !== 0;
        }));
    } else {
        curl_setopt($ch, CURLOPT_POSTFIELDS, file_get_contents('php://input'));
    }
}

if (!empty($headers)) {
    curl_setopt($ch, CURLOPT_HTTPHEADER, $headers);
}

$respuesta = curl_exec($ch);
$codigo = curl_getinfo($ch, CURLINFO_HTTP_CODE);
$tipo = curl_getinfo($ch, CURLINFO_CONTENT_TYPE);

if ($respuesta === false) {
    http_response_code(502);
    header('Content-Type: application/json; charset=utf-8');
    echo json_encode(['error' => 'backend no disponible: ' . curl_error($ch)]);
    curl_close($ch);
    exit;
}
curl_close($ch);

http_response_code($codigo > 0 ? $codigo : 502);
if ($tipo) {
    header('Content-Type: ' . $tipo);
}
header('Cache-Control: no-store');
echo $respuesta;
