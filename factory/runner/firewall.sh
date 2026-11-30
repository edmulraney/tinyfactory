#!/usr/bin/env bash
# Shuts a runner's container out of private addresses and the machine, then runs a command as the runner's user.
# Usage: firewall <command> [argument]...   (as root, in a container given NET_ADMIN, as runner.sh starts each runner)
#        Exits with iptables's error, and runs nothing, when a rule cannot be set (decisions A790a, A790b).
set -euo pipefail

iptables -A OUTPUT -o lo -j ACCEPT
ip6tables -A OUTPUT -o lo -j ACCEPT
# Docker Desktop's resolver, and a home network's router, sit at a private address: only their DNS port stays open.
for server in $(awk '$1 == "nameserver" { print $2 }' /etc/resolv.conf); do
  tables=iptables
  [[ "$server" != *:* ]] || tables=ip6tables
  for protocol in udp tcp; do
    "$tables" -A OUTPUT -d "$server" -p "$protocol" --dport 53 -j ACCEPT
  done
done
# The home network, a VPN such as Tailscale, a cloud's metadata service, the machine at host.docker.internal, and
# multicast and 255.255.255.255, which on Linux reach every service on the machine listening at 0.0.0.0.
for range in 0.0.0.0/8 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 169.254.0.0/16 224.0.0.0/4 240.0.0.0/4; do
  iptables -A OUTPUT -d "$range" -j REJECT
done
# A home network's devices take public IPv6 addresses, so no range picks them out.
ip6tables -A OUTPUT -j REJECT
# sudo, which the runner's user has, would give a job NET_ADMIN to undo the rules, or NET_RAW to send through a packet
# socket, which iptables never filters.
exec setpriv --reuid runner --regid runner --init-groups --bounding-set -net_admin,-net_raw env HOME=/home/runner "$@"
