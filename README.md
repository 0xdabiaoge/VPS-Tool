**BBR**
```
URL="https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/BBR.sh"; if command -v curl >/dev/null 2>&1; then curl -fsSL "$URL" -o BBR.sh; elif command -v wget >/dev/null 2>&1; then wget -qO BBR.sh "$URL"; else echo "请先安装 curl 或 wget"; fi && [ -s BBR.sh ] && bash BBR.sh
```


**自定义带宽刷流，快捷命令：sl**
```
(curl -LfsS https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/vps_flow.sh -o /usr/local/bin/sl || wget -q https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/vps_flow.sh -o /usr/local/bin/sl) && chmod +x /usr/local/bin/sl && sl
```

**singbox出口IP切换，快捷命令：sbout**
```
(curl -LfsS https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/singbox-out.sh -o /usr/local/bin/sbout || wget -q https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/singbox-out.sh -o /usr/local/bin/sbout) && chmod +x /usr/local/bin/sbout && sbout
```

**哪吒探针排查：nzpj**
```
(curl -LfsS https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/incus-nezha.sh -o /usr/local/bin/nzpj || wget -q https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/incus-nezha.sh -o /usr/local/bin/nzpj) && chmod +x /usr/local/bin/nzpj && nzpj
```

**TC限速：tc**
```
(curl -LfsS https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/tc_limit.sh -o /usr/local/bin/tc || wget -q https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/tc_limit.sh -o /usr/local/bin/tc) && chmod +x /usr/local/bin/tc && tc
```

**DDNS域名设置：cfddns**
```
(curl -LfsS https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/Cloudflare-DDNS.sh -o /usr/local/bin/cfddns || wget -q https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/Cloudflare-DDNS.sh -o /usr/local/bin/cfddns) && chmod +x /usr/local/bin/cfddns && cfddns
```

**HE隧道部署：he**
```
(curl -LfsS https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/he-tunnel.sh -o /usr/local/bin/he || wget -q https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/he-tunnel.sh -o /usr/local/bin/he) && chmod +x /usr/local/bin/he && he
```

**域名跳转与阻断：tj**
```
(curl -LfsS https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/site-policy.sh -o /usr/local/bin/tj || wget -q https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/site-policy.sh -o /usr/local/bin/tj) && chmod +x /usr/local/bin/tj && tj
```

**l2tp出口部署：l2tp**
```
(curl -LfsS https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/l2tp-socks-manager.sh -o /usr/local/bin/l2tp || wget -q https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/l2tp-socks-manager.sh -o /usr/local/bin/l2tp) && chmod +x /usr/local/bin/l2tp && l2tp
```

**singbox-tun：sbtun**
```
(curl -LfsS https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/singbox_tun.sh -o /usr/local/bin/sbtun || wget -q https://raw.githubusercontent.com/0xdabiaoge/VPS-Tool/main/singbox_tun.sh -o /usr/local/bin/sbtun) && chmod +x /usr/local/bin/sbtun && sbtun
```
