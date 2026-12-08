#!/bin/sh
set -e

# This script is for handling Gpg4win connections, by creating ONE client connection for the gpg-connect relay. Not 
# meant to be run by hand; 'gpg-connect-relay.sh' starts a 'socat' listener that executes this script once per 
# connection, with the connected client on stdin/stdout.

# The host's emulated socket file written by Gpg4win is laid out as:
# 
#   <decimal TCP port> \n <16 raw nonce bytes>
# 
# A client must connect to 127.0.0.1:<port> on the host and send the 16 nonce bytes before anything else. Afterwards,
# it is an ordinary Assuan stream. The file is read on every connection because the port and nonce changes whenever 
# the host's gpg-agent restarts.

# Environment (exported by 'gpg-connect-relay.sh'):
#   GPG_CONNECT_HOST_SOCKET -> path of the mounted host socket file
#   GPG_CONNECT_HOST_ADDRESS -> name/address the container uses to reach the host

file="${GPG_CONNECT_HOST_SOCKET:?GPG_CONNECT_HOST_SOCKET is not set}"
host="${GPG_CONNECT_HOST_ADDRESS:?GPG_CONNECT_HOST_ADDRESS is not set}"

if [ ! -f "$file" ]; then
    echo "gpg-connect: host socket file $file is missing" >&2

    exit 1
fi

# Port is everything on the first line
port="$(head -n 1 "$file" | tr -d '\r')"
case "$port" in
    ''|*[!0-9]*)
        echo "gpg-connect: $file does not start with a TCP port (got '$port')" >&2

        exit 1
        ;;
esac

# A port line, its newline, and 16 nonce bytes
size="$(wc -c < "$file" | tr -d ' ')"
if [ "$size" -lt $((${#port} + 17)) ]; then
    echo "gpg-connect: $file is too short to hold a port and a 16-byte nonce" >&2

    exit 1
fi

# The nonce is the final 16 bytes. It is piped straight through 'tail' and never stored in a shell variable,
# since it is binary and can hold any byte. 'cat' then forwards the client's side of the conversation. If the host 
# agent hangs up first, 'cat' lingers until the client closes its end, which an Assuan client should do as soon as 
# it sees the agent's reply.
{ tail -c 16 "$file"; cat; } | socat -t 5 - "TCP:${host}:${port},connect-timeout=5"