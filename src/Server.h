#pragma once
// Tiny web server inside the plugin: serves the phone page and talks to it over a WebSocket.
// Only who has the random code in the address (inside the QR) can open it.
#include <arpa/inet.h>
#include <CommonCrypto/CommonDigest.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>
#include <atomic>
#include <cstring>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

class PhoneServer {
public:
    // action: 's' set, 'b' finger down, 'e' finger up, 't' tap (ms since the last one), 'a' automatic tempo.
    std::function<void(char action, int id, float value)> onMessage;
    std::function<std::string()> state;     // JSON pushed to the phones when it changes
    std::string page, token;
    std::atomic<int> phones{0};

    ~PhoneServer() { stop(); }
    bool running() const { return fd >= 0; }
    int port() const { return boundPort; }

    void start() {
        if (running()) return;
        for (int p = 8090; p < 8110 && fd < 0; p++) {
            int s = socket(AF_INET, SOCK_STREAM, 0); int on = 1;
            if (s < 0) return;
            setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &on, sizeof on);
            sockaddr_in a{}; a.sin_family = AF_INET; a.sin_port = htons(p); a.sin_addr.s_addr = INADDR_ANY;
            if (bind(s, (sockaddr*)&a, sizeof a) == 0 && listen(s, 8) == 0) { fd = s; boundPort = p; }
            else close(s);
        }
        if (fd < 0) return;
        quit = false;
        acceptor = std::thread([this] {
            while (!quit) {
                pollfd p{fd, POLLIN, 0};
                if (poll(&p, 1, 100) <= 0) continue;
                int c = accept(fd, nullptr, nullptr);
                if (c < 0) continue;
                if (clients >= 16) { close(c); continue; }
                int on = 1; setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
                setsockopt(c, IPPROTO_TCP, TCP_NODELAY, &on, sizeof on);
                timeval tv{2, 0}; setsockopt(c, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
                clients++;
                std::thread([this, c] { serve(c); close(c); clients--; }).detach();
            }
        });
    }
    void stop() {
        if (fd < 0) return;
        quit = true;
        acceptor.join();
        close(fd); fd = -1;
        while (clients > 0) usleep(5000);     // every client loop notices quit within 50 ms
    }

    static std::string localAddress() {
        std::string best; ifaddrs* list = nullptr;
        if (getifaddrs(&list)) return best;
        for (ifaddrs* i = list; i; i = i->ifa_next) {
            if (!i->ifa_addr || i->ifa_addr->sa_family != AF_INET || (i->ifa_flags & IFF_LOOPBACK) || !(i->ifa_flags & IFF_UP)) continue;
            std::string name = i->ifa_name;
            if (name.rfind("en", 0) != 0 && name.rfind("bridge", 0) != 0) continue;
            char ip[32]; inet_ntop(AF_INET, &((sockaddr_in*)i->ifa_addr)->sin_addr, ip, sizeof ip);
            if (!strncmp(ip, "169.254.", 8)) continue;
            if (best.empty() || name == "en0") best = ip;
        }
        freeifaddrs(list);
        return best;
    }
    std::string url() const {
        std::string ip = localAddress();
        return running() && !ip.empty() ? "http://" + ip + ":" + std::to_string(boundPort) + "/" + token : "";
    }

private:
    std::atomic<int> fd{-1}, clients{0};
    int boundPort = 0;
    std::atomic<bool> quit{false};
    std::thread acceptor;

    static bool sendAll(int c, const std::string& s) {
        size_t k = 0;
        while (k < s.size()) { ssize_t n = send(c, s.data() + k, s.size() - k, 0); if (n <= 0) return false; k += n; }
        return true;
    }
    static std::string frame(int opcode, const std::string& s) {
        std::string f(1, (char)(0x80 | opcode));
        if (s.size() < 126) f += (char)s.size();
        else { f += (char)126; f += (char)(s.size() >> 8); f += (char)(s.size() & 255); }
        return f + s;
    }
    static std::string acceptKey(const std::string& key) {
        std::string k = key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
        unsigned char h[21] = {};
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        CC_SHA1(k.data(), (CC_LONG)k.size(), h);     // mandated by the WebSocket handshake, not security
#pragma clang diagnostic pop
        static const char* t = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        std::string o;
        for (int i = 0; i < 21; i += 3) { int v = h[i] << 16 | h[i + 1] << 8 | h[i + 2]; for (int s = 18; s >= 0; s -= 6) o += t[v >> s & 63]; }
        o.back() = '=';
        return o;
    }
    // false on close, error or shutdown; true with data appended or after the wait
    bool receive(int c, std::string& in, int ms) {
        pollfd p{c, POLLIN, 0}; int r = poll(&p, 1, ms);
        if (quit || r < 0) return false;
        if (r == 0) return true;
        char b[2048]; ssize_t n = recv(c, b, sizeof b, 0);
        if (n <= 0) return false;
        in.append(b, n);
        return true;
    }

    void serve(int c) {
        std::string in; size_t end;
        for (int tries = 0; (end = in.find("\r\n\r\n")) == std::string::npos; tries++)
            if (tries > 100 || in.size() > 16384 || !receive(c, in, 50)) return;
        std::string head = in.substr(0, end); in.erase(0, end + 4);
        std::string path = head.substr(0, head.find("\r\n"));
        if (path.rfind("GET /" + token + "/ws ", 0) == 0) {
            std::string low = head; for (char& ch : low) ch = tolower(ch);
            size_t k = low.find("sec-websocket-key:");
            if (k == std::string::npos) return;
            size_t a = head.find_first_not_of(' ', k + 18), b = head.find("\r\n", a);
            std::string key = head.substr(a, b == std::string::npos ? b : b - a);
            if (!sendAll(c, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + acceptKey(key) + "\r\n\r\n")) return;
            phones++; talk(c, in); phones--;
        } else if (path.rfind("GET /" + token + " ", 0) == 0) {
            sendAll(c, "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Length: " + std::to_string(page.size()) + "\r\n\r\n" + page);
        } else sendAll(c, "HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 0\r\n\r\n");
    }

    void talk(int c, std::string& in) {
        std::string last; int idle = 0; bool down[64] = {};
        bool open = true;
        while (open) {
            if (!receive(c, in, 40)) break;
            while (in.size() >= 2) {
                unsigned char b0 = in[0], b1 = in[1]; size_t len = b1 & 127, h = 2;
                if (len == 126) { if (in.size() < 4) break; len = (unsigned char)in[2] << 8 | (unsigned char)in[3]; h = 4; }
                if (len > 4096 || !(b1 & 128)) { open = false; break; }
                if (in.size() < h + 4 + len) break;
                std::string m = in.substr(h + 4, len);
                for (size_t i = 0; i < len; i++) m[i] ^= in[h + i % 4];
                in.erase(0, h + 4 + len);
                int op = b0 & 15;
                if (op == 8) { open = false; break; }
                if (op == 9) sendAll(c, frame(10, m));
                char action; int id; float v = 0;
                if (op == 1 && sscanf(m.c_str(), "%c %d %f", &action, &id, &v) >= 2 && id >= 0 && id < 64 && strchr("sbeta", action)) {
                    if (action == 'b' || action == 'e') down[id] = action == 'b';
                    onMessage(action, id, v);
                }
            }
            if (!open) break;
            std::string s = state();
            if (s != last || ++idle > 25) { if (!sendAll(c, frame(1, s))) break; last = s; idle = 0; }
        }
        for (int i = 0; i < 64; i++) if (down[i] && !quit) onMessage('e', i, 0);     // phone vanished mid-drag
    }
};
