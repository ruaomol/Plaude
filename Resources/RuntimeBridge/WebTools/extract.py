"""Fetch one public text resource with a pinned address at every hop. No browser state."""
from html.parser import HTMLParser
from http.client import HTTPConnection
from ipaddress import ip_address, ip_network
import json
import re
import socket
import ssl
import subprocess
import sys
from urllib.parse import urljoin, urlsplit

MAX_BYTES = 3 * 1024 * 1024
SYNTHETIC = ip_network("198.18.0.0/15")


def tunnel_address(address):
    # macOS TUN DNS can synthesize 198.18/15 for public hosts. Only accept
    # names over verified TLS, never a literal IP or an ordinary LAN route.
    if sys.platform != "darwin" or address not in SYNTHETIC:
        return False
    route = subprocess.run(["/sbin/route", "-n", "get", str(address)], capture_output=True,
                           timeout=1, check=True).stdout
    return bool(re.search(rb"(?m)^\s*interface:\s*utun\d+\s*$", route))


def public_address(address):
    if address.version == 6:
        # Restrict to native global unicast, excluding transition addresses.
        if address not in ip_network("2000::/3") or address.sixtofour or address.teredo:
            return False
    return address.is_global and not address.is_multicast and not address.is_reserved


def destination(url):
    if len(url) > 8192 or "\\" in url or re.search(r"[\x00-\x20\x7f]", url):
        raise ValueError("Malformed URL")
    parts = urlsplit(url)
    host = (parts.hostname or "").rstrip(".")
    secure = parts.scheme == "https"
    port = 443 if secure else 80
    if (parts.scheme not in {"http", "https"} or parts.port not in (None, port)
            or parts.username is not None or not host or "%" in host):
        raise ValueError("Only public HTTP(S) URLs on standard ports without credentials are supported")
    try:
        literal = ip_address(host)
    except ValueError:
        literal = None
    if literal is not None:
        addresses = [literal]
    else:
        host = host.encode("idna").decode("ascii").lower()
        if (not re.fullmatch(r"(?:[a-z0-9-]{1,63}\.)+[a-z][a-z0-9-]{1,62}", host)
                or host.endswith((".localhost", ".local", ".lan", ".internal", ".arpa", ".home", ".onion"))):
            raise ValueError("Private hostname refused")
        addresses = [ip_address(row[4][0]) for row in socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)]
    if not addresses or not all(public_address(ip) or (
            secure and literal is None and tunnel_address(ip)) for ip in addresses):
        raise ValueError("Private or reserved address refused")
    return parts, host, port, min(addresses, key=lambda ip: ip.version)


def fetch(url):
    for _ in range(5):
        parts, host, port, address = destination(url)
        # Supply an already connected socket so a second DNS lookup cannot
        # replace an approved destination. Host and SNI keep the original name.
        with socket.create_connection((str(address), port), timeout=8) as sock:
            client = HTTPConnection(host, port, timeout=8)
            try:
                if parts.scheme == "https":
                    client.sock = ssl.create_default_context().wrap_socket(sock, server_hostname=host)
                else:
                    client.sock = sock
                target = (parts.path or "/") + ("?" + parts.query if parts.query else "")
                client.request("GET", target, headers={
                    "Host": "[" + host + "]" if address.version == 6 and ":" in host else host,
                    "User-Agent": "Plaude/1.0", "Accept-Encoding": "identity",
                    "Accept": "text/html, application/xhtml+xml, text/plain, text/markdown, application/json"
                })
                with client.getresponse() as response:
                    if response.status in {301, 302, 303, 307, 308}:
                        location = response.getheader("Location")
                        if not location:
                            raise ValueError("Missing redirect URL")
                        url = urljoin(url, location)
                        if parts.scheme == "https" and urlsplit(url).scheme != "https":
                            raise ValueError("Insecure redirect refused")
                        continue
                    if response.status != 200:
                        raise ValueError(f"Page returned HTTP {response.status}")
                    mime = response.headers.get_content_type()
                    if mime not in {"text/html", "application/xhtml+xml", "text/plain", "text/markdown",
                                    "application/json", "application/xml", "text/xml", "text/csv"}:
                        raise ValueError("Unsupported document type. Provide a public text or HTML page")
                    raw = response.read(MAX_BYTES + 1)
                    if len(raw) > MAX_BYTES:
                        raise ValueError("Page larger than 3 MiB")
                    if b"\x00" in raw or response.getheader("Content-Encoding", "identity") != "identity":
                        raise ValueError("Unsupported page encoding")
                    charset = response.headers.get_content_charset() or "utf-8"
                    return url, mime, raw.decode(charset, errors="replace")
            finally:
                client.close()
    raise ValueError("Page has too many redirects")


class Article(HTMLParser):
    skip = {"script", "style", "template", "svg", "nav", "noscript", "iframe", "footer", "aside"}
    blocks = {"article", "main", "p", "li", "br", "pre", "div", "section", "tr",
              "h1", "h2", "h3", "h4", "h5", "h6", "blockquote"}

    def __init__(self):
        super().__init__()
        self.muted = []
        self.title = []
        self.in_title = False
        self.parts = []
        self.focus = []
        self.in_focus = 0

    def handle_starttag(self, tag, attrs):
        if tag in self.skip:
            self.muted.append(tag)
        if self.muted:
            return
        if tag == "title":
            self.in_title = True
        if tag in {"main", "article"}:
            self.in_focus += 1
        if tag in self.blocks:
            self.handle_data("\n")
        if tag in {"td", "th"}:
            self.handle_data("\t")

    def handle_endtag(self, tag):
        if self.muted:
            if tag == self.muted[-1]:
                self.muted.pop()
            return
        if tag == "title":
            self.in_title = False
        if tag in self.blocks:
            self.handle_data("\n")
        if tag in {"main", "article"}:
            self.in_focus = max(0, self.in_focus - 1)

    def handle_data(self, data):
        if self.muted:
            return
        if self.in_title:
            self.title.append(data)
            return
        self.parts.append(data)
        if self.in_focus:
            self.focus.append(data)


def extract(url, offset, limit):
    url, mime, text = fetch(url)
    title = ""
    if mime in {"text/html", "application/xhtml+xml"}:
        parser = Article()
        parser.feed(text)
        parser.close()
        title = " ".join("".join(parser.title).split())[:200]
        text = "".join(parser.focus).strip() or "".join(parser.parts)
        text = "\n".join(line.strip() for line in text.splitlines() if line.strip())
    text = re.sub(r"[\x00-\x08\x0b-\x1f\x7f-\x9f]", "", text.replace("\r\n", "\n")).strip()
    if not text:
        raise ValueError("No static text found. This page may require a browser")
    if offset >= len(text):
        raise ValueError("Offset exceeds page length")
    end = offset + limit
    return dict(url=url, title=title, text=text[offset:end], offset=offset,
                nextOffset=end if end < len(text) else None, length=len(text))


if __name__ == "__main__":
    try:
        result = extract(**json.load(sys.stdin))
    except ValueError as exc:
        result = {"error": str(exc)[:160]}
    except Exception:
        result = {"error": "Could not read public page. Check DNS, TLS, timeout or page encoding"}
    print(json.dumps(result, ensure_ascii=True))
