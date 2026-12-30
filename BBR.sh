#!/usr/bin/env bash
# BBR.sh 2.0 | Debian / Ubuntu | Bash 4.4+
# 不更改转发、RA、路由、现有 qdisc 或 Netplan。DNS 和 BBR 分别提交、分别回滚。
set -Eeuo pipefail
export LC_ALL=C PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
umask 077
help_text(){
cat <<'HELP'
bash BBR.sh                自动启用 BBR、设置默认 fq、配置 Cloudflare 优先和 Google 备用
  --status                 只读查看，不主动访问公网
  --verify                 只读联网检查，不写配置
  --dry-run                探测并预览，不加载模块
  --no-dns                 仅处理 BBR 和默认队列
  --dns-only               仅处理 DNS
  --public-dns             确认允许替换内网 DNS（私有域名可能失效）
  --rollback               撤销最近一次有改动的运行，拒绝覆盖后续修改
  --clean                  清理本版本已结束的历史备份，保留最近一次可回滚记录
默认不接管 DNS64、VPN、未知管理器。DNS 探测会直连公共解析器。
退出码 0 完成，2 部分完成或保护性跳过，1 参数或执行错误。
HELP
}
die(){ echo "错误：$*" >&2; exit 1; }
note(){ echo "提示：$*" >&2; }
mode=apply; dns=1; bbr=1; public=0; rc=0
select_mode(){ [[ $mode == apply ]] || die '操作模式冲突'; mode=$1; }
for arg in "$@"; do
 case $arg in
  -h|--help) help_text; exit 0;;
  --apply) ;;
  --status|--check) select_mode status;;
  --verify|--dry-run|--clean|--rollback) select_mode "${arg#--}";;
  --no-dns) dns=0;;
  --dns-only) bbr=0;;
  --public-dns) public=1;;
  *) die "不支持 $arg。此版本不管理转发或 RA，请查看 --help";;
 esac
done
(( bbr || dns )) || die '不能同时禁用两个模块'
(( BASH_VERSINFO[0]*100+BASH_VERSINFO[1]>=404 )) || die '需要 Bash 4.4+'
need(){ local t; for t; do command -v "$t" >/dev/null || { note "缺少 $t"; return 1; }; done; }
need awk grep sed cat || exit 1
os=$(awk -F= '$1=="ID"{gsub(/"/,"",$2);print $2}' /etc/os-release)
[[ $os == debian || $os == ubuntu ]] || die '只支持 Debian、Ubuntu'
echo "BBR.sh 2.0 | $os | $(uname -rm) | $mode"
base=/var/backups/bbr-v2
conf=/etc/sysctl.d/99-zz-bbr-managed.conf
hook=/etc/dhcp/dhclient-enter-hooks.d/zz-bbr-dns
res=/etc/resolv.conf
resolved=/etc/systemd/resolved.conf.d/99-zz-bbr-dns.conf
nm=/etc/NetworkManager/conf.d/99-zz-bbr-dns.conf
headfile=/etc/resolvconf/resolv.conf.d/head
tag='# Managed by BBR.sh v1'
mark='# Managed by BBR.sh DNS'
active(){ systemctl is-active --quiet "$1" 2>/dev/null; }
case $mode in
 apply|rollback|clean)
  (( EUID==0 )) || die '实际写入需 root'
  need flock mktemp cp mv chmod cmp sha256sum readlink stat sort date || exit 1
  exec 9>/run/bbr-managed.lock
  flock -n 9 || die '有其他实例运行'
  [[ ! -L $base ]] || die '备份路径异常'
  mkdir -p "$base"
  [[ $(stat -c '%u:%a' "$base") == 0:700 ]] || die '备份目录必须为 root:700'
  ;;
esac
# 仅操作本版本固定的文件清单，不执行备份中的命令。
declare -A files=([sys]="$conf" [resolver]="$res" [hosts]=/etc/hosts [hook]="$hook" [resolved]="$resolved" [head]="$headfile" [nm]="$nm")
digest(){ if [[ -f $1 ]]; then sha256sum -- "$1" | awk '{print $1}'; else echo absent; fi; }
reload_dns(){
 case $1 in
  resolved) systemctl restart systemd-resolved;;
  nm) nmcli general reload conf && nmcli general reload dns-rc;;
  resolvconf) resolvconf -u;;
 esac
}
restore(){
 local d=$1 k dst err=0
 for k in sys hook resolver hosts resolved head nm; do
  [[ -f $d/$k.after ]] || continue
  dst=${files[$k]}
  if [[ -L $dst ]]; then err=1; continue; fi
  if [[ -f $d/$k.before ]]; then cp -a -- "$d/$k.before" "$dst" || err=1
  else rm -f -- "$dst" || err=1; fi
 done
 for k in net.ipv4.tcp_congestion_control net.core.default_qdisc; do
  if [[ -f $d/$k.old ]]; then sysctl -q -w "$k=$(<"$d/$k.old")" || err=1; fi
 done
 if [[ -f $d/reload ]]; then reload_dns "$(<"$d/reload")" || err=1; fi
 if (( !err )); then touch "$d/reverted"; fi
 return "$err"
}
history(){
 local r d k latest='' found=0
 local -a runs=()
 mapfile -t runs < <(find "$base" -maxdepth 1 -type d -name 'run-*' | sort -r)
 for r in "${runs[@]}"; do
  [[ ${r##*/} =~ ^run-[0-9]+-[A-Za-z0-9]{8}$ && ! -L $r && -f $r/v2 ]] || continue
  found=0
  for d in "$r"/{dns,bbr}; do
   if [[ -f $d/done && ! -e $d/reverted ]]; then found=1; fi
  done
  if (( found )) && [[ -z $latest ]]; then latest=$r; fi
  if [[ $mode == clean && $r != "$latest" && -f $r/closed ]]; then
   rm -r -- "$r"; echo "已清理 $r"
  fi
 done
 if [[ $mode == clean ]]; then echo "保留恢复点 ${latest:-无}"; return; fi
 [[ -n $latest ]] || die '没有本版本可用的恢复点'
 for d in "$latest"/{dns,bbr}; do
  [[ -f $d/done && ! -e $d/reverted ]] || continue
  for k in "${!files[@]}"; do
   [[ -f $d/$k.after ]] || continue
   [[ ! -L ${files[$k]} && $(digest "${files[$k]}") == "$(<"$d/$k.after")" ]] || die "文件已变化：${files[$k]}"
  done
  for k in net.ipv4.tcp_congestion_control net.core.default_qdisc; do
   if [[ -f $d/$k.new ]]; then [[ $(sysctl -n "$k") == "$(<"$d/$k.new")" ]] || die "$k 已变化"; fi
  done
 done
 for d in "$latest"/{dns,bbr}; do
  if [[ -f $d/done && ! -e $d/reverted ]]; then restore "$d" || die "恢复失败，请检查 $d"; fi
 done
 echo "已恢复 $latest 管理的文件和参数。模块及当前网卡队列未重建。"
}
if [[ $mode == clean || $mode == rollback ]]; then history; exit 0; fi
stage(){
 local k=$1 perm=${2:-644} dst
 dst=${files[$k]}
 [[ ! -L $dst && ( ! -e $dst || -f $dst ) ]] || die "拒绝覆盖 $dst"
 if [[ -f $dst ]] && cmp -s "$D/$k.next" "$dst" && [[ $k != hook || -x $dst ]]; then return 0; fi
 if [[ -e $dst ]]; then
  [[ $(stat -c %h "$dst") == 1 ]] || die "硬链接 $dst"
  if command -v mountpoint >/dev/null && mountpoint -q "$dst"; then die "挂载文件 $dst"; fi
  if command -v lsattr >/dev/null && lsattr -d "$dst" 2>/dev/null | awk '$1~/[ia]/{x=1}END{exit !x}'; then die "文件受保护 $dst"; fi
  cp -a -- "$dst" "$D/$k.before"
 fi
 mkdir -p "$(dirname "$dst")"
 tmp=$(mktemp "$dst.tmp.XXXXXXXX")
 if [[ -f $dst ]]; then cp -a "$dst" "$tmp"; else chmod "$perm" "$tmp"; fi
 cat "$D/$k.next" > "$tmp"
 if [[ $k == hook ]]; then chmod 755 "$tmp"; fi
 digest "$tmp" > "$D/$k.after"
 mv -f -- "$tmp" "$dst"
 tmp=''; changed=1
 echo "已更新 $dst"
}
write_param(){
 local old
 old=$(sysctl -n "$1")
 [[ $old != "$2" ]] || return 0
 echo "$old" > "$D/$1.old"; echo "$2" > "$D/$1.new"
 sysctl -q -w "$1=$2"
 [[ $(sysctl -n "$1") == "$2" ]] || die "回读失败 $1"
 changed=1
}
end_part(){
 local code=$?
 trap - EXIT
 set +e
 if [[ -n $tmp ]]; then rm -f -- "$tmp"; fi
 if (( code )); then
  echo "$part 失败，尝试恢复。"
  restore "$D" || note "恢复不完整！请核对 $D"
 elif (( changed )); then touch "$D/done"; echo "$part 已提交"
 else rm -r -- "$D"; echo "$part 配置一致，无需重写"; fi
 exit "$code"
}
transaction() (
 set -Eeuo pipefail
 local part=$1 D=$run/$1 tmp='' changed=0
 mkdir "$D"
 trap end_part EXIT
 trap 'exit 130' INT HUP TERM
 "apply_$part"
)
# 由独立子 shell 保持 errexit 生效，不用 if transaction ...。
execute(){
 local code
 set +e
 transaction "$1"
 code=$?
 set -e
 if (( code == 130 )); then exit 130; fi
 if (( code )); then rc=2; fi
}
bbr_ok(){ sysctl -n net.ipv4.tcp_available_congestion_control | grep -qw bbr; }
apply_bbr(){
 need sysctl || exit 1
 [[ ! -L $conf ]] || die 'sysctl 文件为链接'
 if [[ -e $conf ]]; then
  [[ $(head -1 "$conf") == "$tag" ]] || die '同名配置非本脚本管理'
  awk 'NR>1 && $0!="net/core/default_qdisc = fq" && $0!="net/ipv4/tcp_congestion_control = bbr"{exit 1}' "$conf" || die '存在旧版转发或自定义设置，请单独核实'
 fi
 if ! bbr_ok; then modprobe tcp_bbr || die '缺少 BBR 或内核不允许加载'; bbr_ok || die 'BBR 不可用'; fi
 local q
 q=$(sysctl -n net.core.default_qdisc)
 if [[ $q != fq && ! -d /sys/module/sch_fq ]]; then modprobe sch_fq || note '未能加载 sch_fq，将由内核实际写入校验'; fi
 case $q in fq|fq_codel|pfifo_fast) ;; *) die "保留自定义默认队列 $q，不接管";; esac
 printf '%s\n' "$tag" 'net/core/default_qdisc = fq' 'net/ipv4/tcp_congestion_control = bbr' > "$D/sys.next"
 write_param net.core.default_qdisc fq
 write_param net.ipv4.tcp_congestion_control bbr
 stage sys
 echo '运行参数已验证：BBR + 默认 fq。不会在线替换现有队列。'
}
cf4=1.1.1.1; gg4=8.8.8.8; cf6=2606:4700:4700::1111; gg6=2001:4860:4860::8888
declare -A paths=() devs=() via=() tcp=() good=()
declare -a servers=()
edges=("$cf4" "$gg4" "$cf6" "$gg6")
family(){ if [[ $1 == *:* ]]; then echo 6; else echo 4; fi; }
queues(){
 local i q
 for i in "${!devs[@]}"; do
  if ! q=$(tc qdisc show dev "$i" 2>/dev/null) || [[ -z $q ]]; then note "$i 队列 UNKNOWN，检查 tc"; continue; fi
  awk -v dev="$i" '$1=="qdisc" && $2!="ingress" && $2!="clsact"{
    if ($4=="root") root=$2
    if ($4=="parent") {n++; if($2=="fq") fq++; list=list" "$5"="$2}
  } END{
    print dev,"根队列",root,"子队列"list
    if(root=="mq" && n) print "实际 fq",fq+0"/"n,(fq==n?"全部生效":(fq?"部分生效":"未切换"))
    else if(root=="fq") print "实际 fq 已生效"
    else if(root=="noqueue") print "无软件队列，不适用"
    else print "保留现有队列，不能确认 fq 已生效"
  }' <<<"$q"
 done
}
inspect(){
 local a f line dev
 sysctl net.ipv4.tcp_available_congestion_control net.ipv4.tcp_congestion_control net.core.default_qdisc || true
 ip -br addr show scope global || true
 for f in 4 6; do ip "-$f" route show default 2>/dev/null || true; done
 for a in "${edges[@]}"; do
  f=$(family "$a")
  line=$(ip "-$f" route get "$a" 2>/dev/null) || continue
  dev=$(awk 'NR==1{for(i=1;i<NF;i++) if($i=="dev") print $(i+1)}' <<<"$line")
  [[ -n $dev && $dev != lo && $line == *" src "* ]] || continue
  paths[$f]=1; devs[$dev]=1; via[$a]=$dev
  echo "IPv$f → $a 出口 $dev"
 done
 for dev in "${!devs[@]}"; do
  local dir=/proc/sys/net/ipv6/conf/$dev
  if [[ -r $dir/accept_ra ]]; then
   echo "$dev IPv6 forwarding=$(<"$dir/forwarding") accept_ra=$(<"$dir/accept_ra")"
   if [[ $(<"$dir/forwarding") == 1 && $(<"$dir/accept_ra") == 1 ]]; then note '内核 RA 可能受转发影响，未更改'; fi
  fi
 done
 queues
 echo "当前 DNS 文件 $(readlink -f "$res" || true)"
 awk '$1=="nameserver"{print $2}' "$res" || true
 if active systemd-resolved; then resolvectl dns || true; resolvectl domain || true; fi
 if [[ -e /etc/sysctl.d/99-bbr-dualstack.conf ]]; then note '仍有旧版双栈转发配置，请检查'; fi
 if command -v systemd-analyze >/dev/null; then
  systemd-analyze cat-config sysctl.d 2>/dev/null | awk '/^[ \t]*net[./](core[./]default_qdisc|ipv4[./]tcp_congestion_control)[ \t]*=/{print "启动配置",$0}' || true
 fi
}
# 对同一 DNS 地址支持两类 RR。无 dig 时只用系统自带解释器。
probe(){
 local a=$1 host=$2 t=$3 transport=+notcp
 if command -v dig >/dev/null; then
  if [[ ${4:-} == tcp ]]; then transport=+tcp; fi
  timeout 4 dig +time=2 +tries=1 "$transport" +noall +answer "@$a" "$host." "$t" 2>/dev/null |
   awk -v t="$t" '$4==t && ((t=="AAAA" && $5~/:/) || (t=="A" && $5~/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/)){ok=1} END{exit !ok}'
 elif command -v python3 >/dev/null; then
  timeout 4 python3 - "$a" "$host" "$t" "${4:-udp}" 2>/dev/null <<'PY'
import socket as s, struct as p, sys,os
a,h,t,m=sys.argv[1:]
typ=1 if t=='A' else 28
q=b''.join(bytes([len(x)])+x.encode() for x in h.split('.'))+b'\0'+p.pack('!HH',typ,1)
i=os.urandom(2)
msg=i+p.pack('!5H',256,1,0,0,0)+q
c=s.socket(s.AF_INET6 if ':' in a else s.AF_INET,s.SOCK_STREAM if m=='tcp' else s.SOCK_DGRAM)
c.settimeout(2); c.connect((a,53))
if m=='tcp':
 c.sendall(p.pack('!H',len(msg))+msg)
 f=c.makefile('rb'); r=f.read(p.unpack('!H',f.read(2))[0])
else:
 c.send(msg); r=c.recv(4096)
flags,n,k=p.unpack('!3H',r[2:8])
if r[:2]!=i or flags&0x820f!=0x8000 or n!=1 or not r[12:].startswith(q): sys.exit(1)
j=12+len(q)
for _ in range(k):
 while r[j] and r[j]<64: j+=r[j]+1
 j+=2 if r[j]>=192 else 1
 rt,cl,ttl,z=p.unpack('!HHIH',r[j:j+10]); j+=10+z
 if rt==typ and cl==1 and z==(4 if typ==1 else 16) and j<=len(r): sys.exit(0)
sys.exit(1)
PY
 elif command -v perl >/dev/null; then
  timeout 4 perl -MSocket=:all -e '
   my ($a,$h,$t,$m)=@ARGV;
   my $v=($a=~/:/);my $af=$v?AF_INET6:AF_INET;my $x=inet_pton($af,$a) or exit 1;
   my $tcp=$m eq "tcp";my $ty=$t eq "A"?1:28;
   socket(my $s,$af,$tcp?SOCK_STREAM:SOCK_DGRAM,0) or exit 1;
   $SIG{ALRM}=sub{exit 1};alarm 2;
   connect($s,$v?pack_sockaddr_in6(53,$x):pack_sockaddr_in(53,$x)) or exit 1;
   my $id=int rand 65536;
   my $q=join("",map{chr(length($_)).$_}split(/\./,$h))."\0".pack("nn",$ty,1);
   my $msg=pack("n6",$id,256,1,0,0,0).$q;
   my $r;
   if($tcp){
     my $buf=pack("n",length $msg).$msg;
     syswrite($s,$buf)==length($buf) or exit 1;
     read($s,my $len,2)==2 or exit 1;
     my $z=unpack("n",$len);read($s,$r,$z)==$z or exit 1;
   }else{send($s,$msg,0) or exit 1; defined recv($s,$r,4096,0) or exit 1}
   my ($i,$fl,$n,$k)=unpack("n4",$r);
   exit 1 unless $i==$id && ($fl&0x820f)==0x8000 && $n==1 && substr($r,12,length $q) eq $q;
   my $j=12+length $q;
   while($k-- && $j<length $r){
     while(1){my $l=ord substr($r,$j++,1);last if !$l;if($l>=192){$j++;last}$j+=$l;exit 1 if $j>=length $r}
     my ($rt,$cl,$ttl,$z)=unpack("nnNn",substr($r,$j,10));$j+=10+$z;
     exit 0 if $rt==$ty && $cl==1 && $z==($ty==1?4:16) && $j<=length $r;
   }exit 1' "$a" "$host" "$t" "${4:-udp}" 2>/dev/null
 else return 1; fi
}
connectivity(){
 local a f t label
 for a in "${edges[@]}"; do
  [[ -n ${via[$a]:-} ]] || continue
  f=$(family "$a"); t=A; if [[ $f == 6 ]]; then t=AAAA; fi
  if [[ -z ${tcp[$f]:-} ]] && timeout 3 bash -c 'exec 3<>"/dev/tcp/$1/443"' _ "$a" 2>/dev/null; then tcp[$f]=1; fi
  if (( dns )); then
   label=失败
   if probe "$a" example.com "$t" || probe "$a" cloudflare.com "$t"; then
    good[$a]=1; label=UDP可用
   fi
   if [[ $mode == verify || -z ${good[$a]:-} ]]; then
    if probe "$a" example.com "$t" tcp; then label="$label，TCP可用"; else label="$label，TCP失败"; fi
   fi
   echo "DNS $a $label"
  fi
 done
 for f in 4 6; do echo "IPv$f 路由=${paths[$f]:-0} TCP443=${tcp[$f]:-0}"; done
 case ${tcp[4]:-0}${tcp[6]:-0} in
  11) echo 'TCP 实测双栈';; 10) echo 'TCP 实测仅 IPv4';; 01) echo 'TCP 实测仅 IPv6';; *) note '测试目标 TCP 均不可达';;
 esac
}
skip(){ note "$*"; return 1; }
sys_lookup(){
 local f=$1 h=$2
 timeout 7 getent "ahostsv$f" "$h." 2>/dev/null | awk -v f="$f" '(f==6 && $1~/:/ && $1!~/^::ffff:/)||(f==4 && $1~/^[0-9.]+$/){ok=1}END{exit !ok}'
}
protect(){
 local x err=0
 if [[ -n ${paths[6]:-} ]]; then
  if sys_lookup 6 ipv4only.arpa; then skip '发现 IPv4-only 域的合成 IPv6 地址，保留 DNS64'; return 1; fi
  if [[ -z ${tcp[4]:-} ]]; then
   sys_lookup 6 example.com || sys_lookup 6 cloudflare.com || { skip '原 IPv6 解析状态不明'; return 1; }
   if command -v dig >/dev/null; then
    x=$(timeout 6 dig +timeout=2 +tries=1 ipv4only.arpa. AAAA +comments +answer 2>/dev/null) || err=1
    if ((err)) || [[ $x != *'status: NOERROR'* ]] || grep -Eq '[[:space:]]IN[[:space:]]+AAAA[[:space:]]' <<<"$x"; then skip '无法排除 DNS64'; return 1; fi
   else
    # getent ahostsv6 可能返回 ::ffff: 映射，单独查询 AF_INET6，拒绝临时故障。
    if command -v python3 >/dev/null; then
     timeout 6 python3 - <<'PY' || err=1
import socket as s,sys
try: s.getaddrinfo('ipv4only.arpa.',None,s.AF_INET6,s.SOCK_STREAM)
except s.gaierror as e: sys.exit(e.errno not in (s.EAI_NONAME,getattr(s,'EAI_NODATA',-5)))
sys.exit(1)
PY
    elif command -v perl >/dev/null; then
     timeout 6 perl -MSocket=:all -e 'my ($e,@l)=getaddrinfo("ipv4only.arpa.",undef,{family=>AF_INET6,socktype=>SOCK_STREAM}); exit !($e && ($e==EAI_NONAME || $e==-5))' || err=1
    else err=1; fi
    if (( err )); then skip 'DNS64 结果不确定'; return 1; fi
   fi
  fi
 fi
 if ip -o link show | grep -Eiq ': (clat|tayga|tun[0-9]|tailscale|warp|wg[0-9]|zt[a-z0-9])'; then skip '发现隧道或转换接口，保留解析策略'; return 1; fi
 if [[ -e /run/cloud-init/network-config.json ]] && grep -Eq '^[[:space:]]*manage_resolv_conf:[[:space:]]*true' /etc/cloud/cloud.cfg /etc/cloud/cloud.cfg.d/*.cfg 2>/dev/null; then skip 'cloud-init 管理 DNS'; return 1; fi
}
choose(){
 local a x dev f owner private allns='' first=4
 need getent timeout readlink hostname paste || return 1
 protect || return 1
 local -a p=() s=()
 local -A familyok=()
 if [[ -z ${tcp[4]:-} && -n ${tcp[6]:-} ]]; then first=6; fi
 for f in "$first" "$((10-first))"; do
  for a in "${edges[@]}"; do
   [[ $(family "$a") == "$f" && -n ${good[$a]:-} ]] || continue
   familyok[$f]=1
   if [[ $a == "$cf4" || $a == "$cf6" ]]; then p+=("$a"); else s+=("$a"); fi
  done
 done
 if (( ! ${#p[@]} || ! ${#s[@]} )); then skip '无同时可用的主备 DNS，保留原解析'; return 1; fi
 if [[ -n ${tcp[4]:-} && -n ${tcp[6]:-} && ( -z ${familyok[4]:-} || -z ${familyok[6]:-} ) ]]; then note '双栈 TCP 仅一族 DNS 可达，使用已验证解析路径'; fi
 servers=("${p[@]}" "${s[@]}")
 backend=plain
 [[ -f $res ]] || { skip '缺少 resolv.conf'; return 1; }
 owner=$(readlink -f "$res") || return 1
 allns=$(awk '$1=="nameserver"{print $2}' "$res")
 case $owner in
  /run/systemd/resolve/stub-resolv.conf|/run/systemd/resolve/resolv.conf)
   active systemd-resolved && need resolvectl || return 1
   backend=resolved
   allns=$(resolvectl dns | cut -d: -f2-) || return 1
   if resolvectl domain | grep -Eq '^Link .*:.*~\.([[:space:]]|$)'; then skip '存在接口级根路由域'; return 1; fi
   if resolvectl status | grep -Eq 'DNSOverTLS=(yes|opportunistic)|\+DNSOverTLS'; then skip '保留加密 DNS 策略'; return 1; fi
   ;;
  /run/resolvconf/resolv.conf)
   [[ -d /etc/resolvconf/resolv.conf.d ]] && need resolvconf || return 1
   backend=resolvconf;;
  /etc/resolv.conf|/run/NetworkManager/resolv.conf)
   if active NetworkManager; then
    need nmcli || return 1
    x=$(nmcli -t -f TYPE,DEVICE connection show --active | awk -F: '$2!="lo"{print}') || return 1
    [[ $x != *$'\n'* && $x =~ ^(802-3-ethernet|802-11-wireless|ethernet|wifi): ]] || { skip 'NetworkManager 多连接或 VPN'; return 1; }
    if grep -El '^\[global-dns|^dns=(none|dnsmasq)' /etc/NetworkManager/NetworkManager.conf /etc/NetworkManager/conf.d/*.conf 2>/dev/null | grep -Fvx "$nm" >/dev/null; then skip '已有 NetworkManager DNS 策略'; return 1; fi
    backend=nm
   elif [[ -L $res ]] || active systemd-resolved || active dhcpcd || grep -Eqi 'NetworkManager|dhcpcd|tailscale|generated by (cloud-init|resolvconf)' "$res"; then
    skip '其他服务管理 DNS'; return 1
   elif [[ -e $hook ]] || ( [[ -x /sbin/dhclient-script && -d /etc/dhcp/dhclient-enter-hooks.d ]] && { pgrep -x dhclient >/dev/null 2>&1 || grep -Eqs '^[[:space:]]*iface .* (inet|inet6) dhcp' /etc/network/interfaces /etc/network/interfaces.d/*; } ); then
    need run-parts sh || return 1
    backend=dhclient
   fi
   ;;
  *) skip "未识别的链接 $owner"; return 1;;
 esac
 if [[ $backend != resolved ]] && grep -Eqi '^[[:space:]]*nameserver[[:space:]]+(127\.|::1([[:space:]]|$))' "$res"; then skip '保护本地 DNS 代理'; return 1; fi
 if (( ! public )) && grep -Eiq '(^|[[:space:]])(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|169\.254\.|100\.(6[4-9]|[789][0-9]|1[01][0-9]|12[0-7])\.|f[cd][0-9a-f]{2}:|fe80:)' <<<"$allns"; then
  skip '存在内网 DNS，默认保护。确认无需私有解析后才用 --public-dns'; return 1
 fi
 if (( ${#devs[@]} != 1 )); then skip '多出口，保留分流 DNS'; return 1; fi
 for dev in "${!devs[@]}"; do uplink=$dev; done
 [[ $uplink =~ ^[a-zA-Z0-9_.-]+$ ]] || return 1
 if [[ $backend != resolved ]]; then servers=("${servers[@]:0:3}"); fi
 if grep -Eq '^options .*rotate' "$res"; then note '原解析器启用 rotate，主备顺序可能轮换'; fi
 echo "DNS 方案：$backend | ${servers[*]}（配置顺序，不保证严格主备）"
}
check_dns(){
 local actual f
 if [[ $backend == resolved ]]; then
  actual=$(resolvectl dns | awk '/^Global:/{ $1="";sub(/^ /,"");print }') || return 1
  resolvectl domain | grep -E '^Global:.*~\.([[:space:]]|$)' >/dev/null || return 1
  resolvectl dns
 else
  actual=$(awk '$1=="nameserver" && ++n<=3{print $2}' "$res" | paste -sd ' ' -)
 fi
 [[ " $actual " == " ${servers[*]} "* ]] || { note "DNS 顺序不符：$actual"; return 1; }
 for f in 4 6; do
  [[ -n ${tcp[$f]:-} || -n ${paths[$f]:-} ]] || continue
  sys_lookup "$f" example.com || sys_lookup "$f" cloudflare.com || { note "系统 IPv$f 解析失败"; return 1; }
 done
}
guard_host(){
 local hn record addr fqdn
 hn=$(hostname)
 [[ $hn =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ && -f /etc/hosts ]] || return 0
 if grep -Fq '# BBR.sh local hostname' /etc/hosts; then
  addr=$(awk '/# BBR.sh local hostname/{print $1; exit}' /etc/hosts)
  if ! ip -o addr show scope global | awk '{split($4,a,"/");print a[1]}' | grep -Fx "$addr" >/dev/null; then die '原 hosts 管理地址已变化，请核实'; fi
  return 0
 fi
 if getent -s files hosts "$hn" >/dev/null; then return 0; fi
 record=$(timeout 5 getent hosts "$hn" | head -1 || true)
 [[ -n $record ]] || return 0
 read -r addr fqdn _ <<<"$record"
 [[ $addr =~ ^[0-9a-fA-F:.]+$ && $fqdn =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]] || return 0
 if ip -o addr show scope global | awk '!/ temporary /{split($4,a,"/");print a[1]}' | grep -Fx "$addr" >/dev/null; then
  cat /etc/hosts > "$D/hosts.next"
  printf '\n%s %s %s # BBR.sh local hostname\n' "$addr" "$fqdn" "$hn" >> "$D/hosts.next"
  stage hosts
  getent -s files hosts "$hn" >/dev/null || die '本机名保护失败'
 fi
}
owned(){ [[ ! -e $1 || $(head -1 "$1") == "$mark" ]] || die "非托管配置 $1"; }
test_hook(){
 sh -n "$1" && sh -eu -c '
  interface=$2; reason=RENEW; new_domain_name_servers=old
  . "$1"
  test "$new_domain_name_servers" = "$3"
  reason=RENEW6; new_dhcp6_name_servers=old; new_dhcp6_domain_search=local
  . "$1"
  test "$new_dhcp6_name_servers" = "$3"
  test "$new_dhcp6_domain_search" = local
  interface=other-$2; reason=BOUND; new_domain_name_servers=unchanged
  . "$1"
  test "$new_domain_name_servers" = unchanged
 ' sh "$1" "$uplink" "${servers[*]}"
}
apply_dns(){
 local list
 guard_host
 case $backend in
  resolved)
   owned "$resolved"
   printf '%s\n[Resolve]\nDNS=\nDNS=%s\nDomains=~.\n' "$mark" "${servers[*]}" > "$D/resolved.next"
   stage resolved;;
  nm)
   owned "$nm"
   list=$(IFS=,;echo "${servers[*]}")
   printf '%s\n[global-dns-domain-*]\nservers=%s\n' "$mark" "$list" > "$D/nm.next"
   stage nm;;
  resolvconf)
   {
    echo "$mark"; printf 'nameserver %s\n' "${servers[@]}"; echo '# End BBR.sh DNS'
    if [[ -f $headfile ]]; then sed '/^# Managed by BBR.sh DNS$/,/^# End BBR.sh DNS$/d' "$headfile"; fi
   } > "$D/head.next"
   stage head;;
  plain|dhclient)
   if [[ $backend == dhclient ]]; then
    owned "$hook"
    # 修改租约交给原脚本的 DNS 列表，不屏蔽原函数、搜索域和其他接口。
    {
     echo "$mark"
     printf 'if [ "${interface:-}" = "%s" ]; then\n' "$uplink"
     echo ' case "${reason:-}" in'
     printf "  BOUND|RENEW|REBIND|REBOOT|TIMEOUT) new_domain_name_servers='%s' ;;\n" "${servers[*]}"
     echo '  BOUND6|RENEW6|REBIND6|REBOOT6)'
     echo '   if [ -n "${new_dhcp6_name_servers:-}${new_dhcp6_domain_search:-}" ] || ! grep -q "^nameserver " /etc/resolv.conf; then'
     printf "    new_dhcp6_name_servers='%s'\n" "${servers[*]}"
     echo '    if [ -z "${new_dhcp6_domain_search:-}" ]; then'
     echo '     new_dhcp6_domain_search=$(sed -n "s/^search[[:space:]]*//p" /etc/resolv.conf | head -1)'
     echo '    fi'
     echo '   fi ;;'
     printf ' esac\nfi\n'
    } > "$D/hook.next"
    test_hook "$D/hook.next" || die "DHCP 续租交叉验证失败"
    stage hook 755
    run-parts --test "$(dirname "$hook")" | grep -Fx "$hook" >/dev/null || die '钩子未被识别'
   fi
   awk '$1!="nameserver"{print}' "$res" > "$D/resolver.next"
   printf 'nameserver %s\n' "${servers[@]}" >> "$D/resolver.next"
   stage resolver;;
 esac
 if [[ -e $D/resolved.after || -e $D/head.after || -e $D/nm.after ]]; then
  echo "$backend" > "$D/reload"
  reload_dns "$backend"
 fi
 check_dns || die 'DNS 配置或系统解析未通过'
 echo 'DNS 文件与系统解析已验证，持久化需在实际续租或重启后复查。'
}
verify_web(){
 local f h ok
 for f in 4 6; do
  [[ -n ${paths[$f]:-} ]] || continue
  ok=0
  for h in www.cloudflare.com www.debian.org; do
   if command -v curl >/dev/null && curl "-$f" -fsS --max-time 7 --noproxy '*' -o /dev/null -w "IPv$f HTTPS %{http_code} %{remote_ip}\n" "https://$h/" 2>/dev/null; then ok=1; break; fi
  done
  if (( !ok )); then note "IPv$f HTTPS 未验证，检查 curl、证书和出口"; rc=2; fi
 done
}
need ip || exit 1
inspect
if [[ $mode == status ]]; then exit 0; fi
if [[ $mode == apply ]]; then
 run=$(mktemp -d "$base/run-$(date +%s%N)-XXXXXXXX")
 touch "$run/v2"
 if (( bbr )); then execute bbr; fi
fi
if [[ $mode == dry-run ]]; then
 if (( bbr )); then echo "计划启用 BBR 和默认 fq，保留正在运行的队列"; fi
fi
if [[ $mode == verify ]] && (( bbr )); then
 for dev in "${!devs[@]}"; do
  if ! tc qdisc show dev "$dev" 2>/dev/null | awk '$4=="root"{root=$2} $4=="parent"{n++;if($2=="fq") f++} END{exit !(root=="fq" || (root=="mq" && n && n==f))}'; then note "$dev 未完全确认实际 fq，未强制修改"; rc=2; fi
 done
 if [[ $(sysctl -n net.ipv4.tcp_congestion_control) != bbr || $(sysctl -n net.core.default_qdisc) != fq ]] ||
    ! grep -Fxq 'net/core/default_qdisc = fq' "$conf" || ! grep -Fxq 'net/ipv4/tcp_congestion_control = bbr' "$conf"; then note 'BBR 运行值或持久化文件未通过'; rc=2; fi
fi
if (( dns )) || [[ $mode == verify ]]; then
 if need timeout; then
  connectivity
  if (( ! ${#tcp[@]} )); then note 'TCP 未验证，保留 DNS'; rc=2
  elif (( dns )); then
   if choose; then
    case $mode in
     apply) execute dns;;
     verify)
      if ! check_dns; then rc=2; fi
      case $backend in
       dhclient) if [[ ! -x $hook ]] || ! grep -Fq 'if [ "${interface:-}" = "' "$hook" || ! grep -Fq "new_domain_name_servers='${servers[*]}'" "$hook" || ! grep -Fq "new_dhcp6_name_servers='${servers[*]}'" "$hook"; then note '续租钩子未通过'; rc=2; fi;;
       resolved) grep -Fxq "DNS=${servers[*]}" "$resolved" || rc=2;;
       nm) grep -Fxq "servers=$(IFS=,;echo "${servers[*]}")" "$nm" || rc=2;;
       resolvconf) grep -Fxq "$mark" "$headfile" || rc=2;;
      esac;;
    esac
   else note '跳过 DNS，原解析保留'; rc=2; fi
  fi
  if [[ $mode != dry-run ]]; then verify_web; fi
 else rc=2; fi
fi
if [[ $mode == apply ]]; then
 if [[ -d $run/dns || -d $run/bbr ]]; then
  if [[ ! -d $run/dns || -f $run/dns/done || -f $run/dns/reverted ]] && [[ ! -d $run/bbr || -f $run/bbr/done || -f $run/bbr/reverted ]]; then touch "$run/closed"; fi
  echo "本次记录 $run"
 else rm -- "$run/v2"; rmdir "$run"; fi
 if (( bbr )); then queues; fi
fi
if (( rc )); then note '部分完成或检查未通过，请查看上方分项。'; else echo "$mode 完成。实际队列以上方 tc 为准。"; fi
exit "$rc"
