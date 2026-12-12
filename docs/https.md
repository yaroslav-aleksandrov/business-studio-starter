# Protected browser access on a fresh Business Studio VPS

After completing CloudCLI's initial account setup over the SSH tunnel, keep the tunnel open and run as root from a local VPS console:

    bash scripts/web.sh PUBLIC_IPV4

Use the actual IPv4 assigned to the VPS. Set a new, distinct Studio access password at the hidden prompts. Caddy uses Let's Encrypt's shortlived profile and HTTP-01 (public TCP 80 is required). The installer checks for a trusted certificate and an unauthenticated redirect before persisting the new units. It is intentionally not an upgrader and does not replace existing managed files. Run it on a dedicated host; its own ingress chain permits inbound TCP 22, 80 and 443, established connections, ICMP and DHCP, and blocks other unsolicited inbound traffic.

The public address shows the Studio password gate, then CloudCLI's own sign-in. CloudCLI and the gate bind to loopback; Caddy retains application Authorization headers after the outer gate succeeds. The existing SSH tunnel is unaffected. The access cookie lasts eight hours. For a shared browser, clear the site data or close the private window when finished.

To deliberately take public access offline without stopping CloudCLI or closing SSH, stop and disable studio-caddy.service. The separate Studio firewall can be left running. If TLS or the preflight checks fail, do not disable certificate verification; continue using the SSH tunnel and inspect the reported error. A restart of the VPS is not needed to install the front end.
