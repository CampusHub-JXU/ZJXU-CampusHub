# Network FAQ

## Which campus domains are used?

CampusHub uses services under `*.zjxu.edu.cn`, including:

- `newca.zjxu.edu.cn`
- `jwzx.zjxu.edu.cn`
- `mobilehall.zjxu.edu.cn`
- `jwc.zjxu.edu.cn`

## Why does a campus service time out?

On iOS or mobile data, the IPv4-only `newca.zjxu.edu.cn` and `mobilehall.zjxu.edu.cn` may time out.

On Android, campus traffic is bound to the physical non-VPN network.

## What should I do?

1. Disable VPN, proxy, or traffic-capture tools.
2. If using a proxy rule set, add:

   ```text
   DOMAIN-SUFFIX,zjxu.edu.cn,DIRECT
   ```

3. Connect to campus Wi-Fi.
4. When `jwzx.zjxu.edu.cn` is reachable, use the standalone student ID login.
