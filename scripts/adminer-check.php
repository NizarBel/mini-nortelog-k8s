// Se ejecuta dentro del Pod de Adminer (make db-test): resuelve el Service "postgres"
// por DNS y abre una conexión TCP al puerto 5432, igual que hace Adminer al iniciar sesión.
$ip = gethostbyname("postgres");
$s = @fsockopen("postgres", 5432, $errno, $errstr, 5);
echo "postgres -> $ip:5432 " . ($s ? "conecta" : "NO conecta ($errstr)") . PHP_EOL;
exit($s ? 0 : 1);
