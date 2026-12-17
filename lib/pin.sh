# Multiple OpenSSL and systemd processes need the same PIN. Only the
# temporary filename enters their configuration. Never log the PIN.
test "$(stat -f -c %T /dev/shm)" = tmpfs
export OPENSSL_MODULES="$providerModules" OPENSSL_CONF=$dir/openssl.cnf
cat > "$OPENSSL_CONF" <<CONF
openssl_conf = init
[init]
providers = providers
[providers]
default = normal
pkcs11 = token
[normal]
activate = 1
[token]
pkcs11-module-token-pin = file:$dir/pin
$providerOptions
activate = 1
CONF
IFS= read -rs -p 'Signing token PIN: ' pin </dev/tty
echo
printf '%s' "$pin" > "$dir/pin"
unset pin
echo "Touch the signing token each time it flashes. There may be a pause between signatures."
