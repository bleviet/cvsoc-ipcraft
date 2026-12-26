#!/usr/bin/env bash
# board-ssh.sh - ssh to the board, also from WSL2 and without knowing the address.
#
#   board-ssh.sh [ssh options] root@<board> [command]
#   board-ssh.sh --address <board>      print the address, for more than one command
#
# <board> is an IPv4 address, a host name, an IPv6 address with its interface
# (fe80::1%eth0), or:
#   auto        look for a board on a network cable of this Windows PC
#   fe80::1%8   an address that `auto` has found: the number is Windows' interface
#   169.254.1.2 a fixed address for a direct cable
#
# Without a router the board has only a link-local IPv6 address, a new one at every
# start, and WSL2 cannot reach it. Windows can, so a small program there passes the
# connection on. ssh then calls the board de10nano: settings such as IdentityFile
# can be in ~/.ssh/config under that name.
#
# BatchMode: a missing SSH key is reported at once instead of asking for a password,
# which nobody can answer when the command runs in the background. Your own options
# count first, so this installs a key with the password of the board:
#   board-ssh.sh -o BatchMode=no root@auto 'mkdir -p .ssh; cat >> .ssh/authorized_keys' < key.pub

DEFAULTS=(-o LogLevel=ERROR -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new)

# /dev/null: PowerShell would otherwise swallow the input that is for the board.
windows() { powershell.exe -NoProfile -NonInteractive -Command "$1" < /dev/null | tr -d '\r'; }

# The last address is tried first. Then all LED servers on the cables are asked for
# their pattern: they answer with their address. (Windows hides the answers to a ping
# of all devices.) A server that is being debugged would stop at a breakpoint instead.
LAST=${XDG_CACHE_HOME:-$HOME/.cache}/cvsoc-board-address

find_board() {
  if [ "$(wslinfo --networking-mode 2>/dev/null)" != nat ]; then
    echo "Name the board: BOARD=192.168.1.100 (make -C 11_ethernet_hps_led find-board looks for it)" >&2
    return 1
  fi
  local last found
  last=$(grep -xE 'fe80:[0-9a-f:]+%[0-9]+' "$LAST" 2>/dev/null)
  found=$(windows '
    $v6 = [Net.Sockets.AddressFamily]::InterNetworkV6
    function Has-Ssh($address) {
      $client = New-Object Net.Sockets.TcpClient($v6)
      try { $client.ConnectAsync($address, 22).Wait(1000) } catch { $false } finally { $client.Close() }
    }
    $last = "'"$last"'"
    if ($last -and (Has-Ssh $last)) { $last; exit }
    $cables = Get-NetAdapter -Physical | ? { $_.Status -eq "Up" -and $_.PhysicalMediaType -eq "802.3" }
    foreach ($cable in $cables.ifIndex) {
      $udp = New-Object Net.Sockets.UdpClient($v6)
      $udp.Client.ReceiveTimeout = 1000
      $all = New-Object Net.IPEndPoint([Net.IPAddress]::Parse("ff02::1%$cable"), 5005)
      $from = New-Object Net.IPEndPoint([Net.IPAddress]::IPv6Any, 0)
      foreach ($try in 1..2) {
        try {
          [void]$udp.Send([byte[]](2, 0), 2, $all)
          [void]$udp.Receive([ref]$from)
          if (Has-Ssh "$($from.Address)") { "$($from.Address)"; exit }
        } catch {}
      }
    }' 2>/dev/null | head -n 1)
  if [ -z "$found" ]; then
    echo "No board found on a network cable of this PC. Has Linux started (about 20 seconds)?" >&2
    echo "The search needs the LED server (port 5005) of the images of phases 11 and 16." >&2
    echo "Otherwise name the board: BOARD=192.168.1.100" >&2
    return 1
  fi
  mkdir -p "$(dirname "$LAST")" && echo "$found" > "$LAST"
  echo "$found"
}

if [ "$1" = --address ]; then
  if [ "$2" = auto ]; then find_board; else echo "$2"; fi
  exit
fi

if [ "$1" = --relay ]; then
  exec powershell.exe -NoProfile -NonInteractive -Command "
    \$client = New-Object Net.Sockets.TcpClient([Net.IPAddress]::Parse('$2').AddressFamily)
    \$client.NoDelay = \$true
    \$client.Connect('$2', 22)
    \$net = \$client.GetStream()
    \$up = [Console]::OpenStandardInput().CopyToAsync(\$net, 4096)
    \$down = \$net.CopyToAsync([Console]::OpenStandardOutput(), 65536)
    [void][Threading.Tasks.Task]::WaitAny(@(\$up, \$down))"
fi

args=("$@") host=0
for i in "${!args[@]}"; do
  case ${args[i]} in
    root@auto) address=$(find_board) || exit 1 ;;
    root@fe80:*%[0-9]*) address=${args[i]#root@} ;;
    root@169.254.*)
      address=${args[i]#root@}
      command -v powershell.exe >/dev/null || { host=$i; break; } ;;
    root@*) host=$i; break ;;
    *) continue ;;
  esac
  host=$i
  args[i]=root@de10nano
  # %% because ssh replaces single % signs
  DEFAULTS+=(-o HostKeyAlias=de10nano -o ProxyCommand="'$(realpath "$0")' --relay '${address/\%/%%}'")
  break
done
exec ssh "${args[@]:0:host}" "${DEFAULTS[@]}" "${args[@]:host}"
