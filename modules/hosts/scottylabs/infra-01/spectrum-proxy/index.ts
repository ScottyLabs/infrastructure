interface Env {
  INFRA_01: Fetcher;
  // SPECTRUM.target of the served name, a PROXY protocol listener on infra-01
  TARGET: string;
}

function split(address: string) {
  const colon = address.lastIndexOf(":");

  return [address.slice(0, colon).replaceAll(/^\[|\]$/gu, ""), address.slice(colon + 1)];
}

/** Builds the PROXY protocol v1 line that tells the server on infra-01 who the client is. */
function proxyHeader({ remoteAddress, localAddress }: SocketInfo) {
  if (remoteAddress === undefined || localAddress === undefined) {
    return "PROXY UNKNOWN\r\n";
  }

  const [sourceIp, sourcePort] = split(remoteAddress);
  const [destinationIp, destinationPort] = split(localAddress);
  const family = sourceIp.includes(":") ? "TCP6" : "TCP4";

  return `PROXY ${family} ${sourceIp} ${destinationIp} ${sourcePort} ${destinationPort}\r\n`;
}

export default {
  /**
   * Forwards a Cloudflare Spectrum connection to TARGET on infra-01 over the Cloudflare Tunnel.
   * Cloudflare Tunnel hostnames alone can't serve SSH or Headscale.
   */
  async connect(socket, env) {
    const info = await socket.opened;
    const upstream = env.INFRA_01.connect(env.TARGET);
    const writer = upstream.writable.getWriter();
    await writer.write(new TextEncoder().encode(proxyHeader(info)));
    writer.releaseLock();

    try {
      await Promise.all([
        socket.readable.pipeTo(upstream.writable),
        upstream.readable.pipeTo(socket.writable),
      ]);
    } finally {
      await Promise.allSettled([socket.close(), upstream.close()]);
    }
  },
} satisfies ExportedHandler<Env>;
