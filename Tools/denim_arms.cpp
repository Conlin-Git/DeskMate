#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <map>
#include <simd/simd.h>
#include <string>
#include <vector>
using namespace std;
using namespace simd;
using V = simd_float3;
using T = array<int, 3>;
struct Aabb {
    V lo, hi;
    bool cross(const Aabb &a) const { return simd_all(lo <= a.hi) && simd_all(a.lo <= hi); }
    void add(Aabb a) {
        lo = simd_min(lo, a.lo);
        hi = simd_max(hi, a.hi);
    }
};
struct Node {
    int left = -1, right = -1, start, end;
    Aabb bb;
};
template <class F> void read(FILE *f, F &v, size_t n) {
    v.resize(n);
    if (fread(v.data(), sizeof(v[0]), n, f) != n)
        abort();
}
using P = array<float, 3>;
using J = array<int, 4>;
// Build the tree once in the rest pose. Refit its boxes from the skinned
// vertices in millimeters after each joint correction.
struct Mesh {
    vector<V> pt;
    vector<P> rest, seat;
    vector<J> joints;
    vector<simd_float4> weights;
    vector<int> id;
    vector<T> faces;
    vector<Node> nodes;
    int num, mode;
    int build(int a, int b) {
        int me = nodes.size();
        nodes.push_back({-1, -1, a, b, {}});
        if (b - a > 6) {
            auto middle = [&](T i) { return pt[i[0]] + pt[i[1]] + pt[i[2]]; };
            V mi = middle(faces[a]), ma = mi;
            for (int i = a + 1; i < b; i++) {
                V v = middle(faces[i]);
                mi = simd_min(mi, v);
                ma = simd_max(ma, v);
            }
            V d = ma - mi;
            int ax = d.y > d.x ? 1 : 0;
            if (d.z > d[ax])
                ax = 2;
            int k = (a + b) / 2;
            nth_element(faces.begin() + a, faces.begin() + k, faces.begin() + b,
                        [&](T t, T u) { return middle(t)[ax] < middle(u)[ax]; });
            nodes[me].left = build(a, k);
            nodes[me].right = build(k, b);
        }
        return me;
    }
    void load(FILE *f) {
        int nf;
        if (fread(&num, 4, 1, f) != 1 || fread(&nf, 4, 1, f) != 1 || fread(&mode, 4, 1, f) != 1 ||
            num <= 0 || nf <= 0)
            abort();
        read(f, rest, num);
        read(f, joints, num);
        read(f, weights, num);
        read(f, faces, nf);
        read(f, id, num);
        if (mode)
            read(f, seat, num);
        for (P v : rest)
            pt.push_back(V{v[0], v[1], v[2]});
        nodes.reserve(nf);
        build(0, nf);
    }
    void pose(const simd_float4x4 *mat, const simd_float4 *baked, bool sit) {
        if (mode && baked) {
            for (int i = 0; i < num; i++)
                pt[i] = baked[id[i]].xyz * 1000;
        } else {
            const auto &src = (mode && sit) ? seat : rest;
            for (int i = 0; i < num; i++) {
                const P &p = src[i];
                auto q = simd_make_float4(p[0], p[1], p[2], 1);
                simd_float4 v{};
                for (int j = 0; j < 4; j++)
                    if (weights[i][j] > 0)
                        v += simd_mul(mat[joints[i][j]], q) * weights[i][j];
                pt[i] = v.xyz * 1000;
            }
        }
        for (int i = (int)nodes.size() - 1; i >= 0; i--) {
            Node &n = nodes[i];
            if (n.left < 0) {
                V a = pt[faces[n.start][0]];
                n.bb = {a, a};
                for (int t = n.start; t < n.end; t++)
                    for (int v : faces[t]) {
                        n.bb.lo = simd_min(n.bb.lo, pt[v]);
                        n.bb.hi = simd_max(n.bb.hi, pt[v]);
                    }
            } else {
                n.bb = nodes[n.left].bb;
                n.bb.add(nodes[n.right].bb);
            }
        }
    }
};
inline bool seg(V p, V q, V a, V b, V c) {
    V e = b - a, f = c - a, s = q - p, h = simd_cross(s, f), t = p - a;
    float d = simd_dot(e, h);
    if (fabs(d) < 1e-6f)
        return false;
    float u = simd_dot(t, h) / d;
    if (u < 0 || u > 1)
        return false;
    V j = simd_cross(t, e);
    float v = simd_dot(s, j) / d;
    if (v < 0 || u + v > 1)
        return false;
    float k = simd_dot(f, j) / d;
    return k > 0 && k < 1;
}
bool tri(V a, V b, V c, V d, V e, V f) {
    if (!Aabb{simd_min(a, simd_min(b, c)), simd_max(a, simd_max(b, c))}.cross(
            {simd_min(d, simd_min(e, f)), simd_max(d, simd_max(e, f))}))
        return false;
    return seg(a, b, d, e, f) || seg(b, c, d, e, f) || seg(c, a, d, e, f) || seg(d, e, a, b, c) ||
           seg(e, f, a, b, c) || seg(f, d, a, b, c);
}
bool intersects(const Mesh &a, int i, const Mesh &b, int j) {
    const Node &A = a.nodes[i], &B = b.nodes[j];
    if (!A.bb.cross(B.bb))
        return false;
    if (A.left < 0 && B.left < 0) {
        for (int u = A.start; u < A.end; u++) {
            auto t = a.faces[u];
            for (int v = B.start; v < B.end; v++) {
                auto s = b.faces[v];
                if (tri(a.pt[t[0]], a.pt[t[1]], a.pt[t[2]], b.pt[s[0]], b.pt[s[1]], b.pt[s[2]])) {
                    return true;
                }
            }
        }
    } else if (B.left < 0 || (A.left >= 0 && (A.end - A.start) > (B.end - B.start))) {
        return intersects(a, A.left, b, j) || intersects(a, A.right, b, j);
    } else {
        return intersects(a, i, b, B.left) || intersects(a, i, b, B.right);
    }
    return false;
}
using Mat = simd_float4x4;
using Rot = simd_float3x3;
using Track = array<V, 4>;
struct Frame {
    Mat m[81];
    vector<simd_float4> points;
    Track fix{};
    bool seated = false;
    bool needed[2] = {false, false};
};
Mesh mesh[5];
Mat bindWorld[80];
Mat pivot(V p, V w) {
    float a = length(w);
    if (a < 1.e-7f)
        return matrix_identity_float4x4;
    Mat q = simd_matrix4x4(simd_quaternion(a, w / a));
    q.columns[3].xyz = p - simd_mul(q, simd_make_float4(p, 0)).xyz;
    return q;
}
Rot rotation(Mat q) {
    return simd_matrix(normalize(q.columns[0].xyz), normalize(q.columns[1].xyz),
                       normalize(q.columns[2].xyz));
}
void targets(Frame &f) {
    for (int i = 0; i < 3; i++)
        mesh[i].pose(f.m, f.points.empty() ? nullptr : f.points.data(), f.seated);
}
struct Arm {
    Frame &f;
    int index;
    int base;
    Mat m[81];
    V shoulder, elbow, palm;
    Rot upper, fore;
    Arm(Frame &f, int ix) : f(f), index(ix), base(ix ? 33 : 9) {
        for (int i = 0; i < 81; i++)
            m[i] = f.m[i];
        auto bone = [&](int i) { return simd_mul(m[base + i], bindWorld[base + i]); };
        auto a = bone(0), b = bone(1);
        shoulder = a.columns[3].xyz;
        elbow = b.columns[3].xyz;
        palm = bone(11).columns[3].xyz;
        upper = rotation(a);
        fore = rotation(b);
    }
    // Compose local rotations around the shoulder and elbow. All finger bones
    // follow their parent, with no additional displacement or scale.
    void apply(V u, V v) {
        Mat s = pivot(shoulder, simd_mul(upper, u));
        Mat t = simd_mul(s, pivot(elbow, simd_mul(fore, v)));
        for (int i = base; i < base + 23; i++)
            m[i] = simd_mul(i == base ? s : t, f.m[i]);
    }
    bool overlap(V u, V v) {
        apply(u, v);
        Mesh &arm = mesh[3 + index];
        arm.pose(m, nullptr, false);
        for (int j = 0; j < 3; j++)
            if (intersects(mesh[j], 0, arm, 0))
                return true;
        return false;
    }
    void solve(const Track &prev, bool clap, bool refine = false) {
        auto &u = f.fix[2 * index], &v = f.fix[2 * index + 1];
        if (!overlap(u, v))
            return;
        f.needed[index] = true;
        const V old = prev[index * 2], oldF = prev[index * 2 + 1];
        V axis = normalize(palm - shoulder), side = f.m[3].columns[0].xyz * (index ? -1.0f : 1.0f);
        V out = simd_cross(axis, side);
        if (length(out) < .1f)
            out = simd_cross(axis, f.m[3].columns[2].xyz);
        out = normalize(out);
        V tangent = simd_cross(out, axis);
        vector<pair<V, V>> dirs;
        auto add = [&](V a, V b) {
            dirs.emplace_back(simd_mul(transpose(upper), a), simd_mul(transpose(fore), b));
        };
        float prevSize = sqrtf(length_squared(old) + length_squared(oldF));
        if (prevSize > .003)
            dirs.emplace_back(old / prevSize, oldF / prevSize);
        // Prefer twisting around the shoulder-to-palm axis during a clap.
        if (clap) {
            add(axis * 1.65, V{});
            add(-axis * 1.65, V{});
        }
        for (int i : {0, 1, -1, 2, -2, 3, -3, 4}) {
            float p = i * M_PI / 4;
            V tilt = out * cosf(p) + tangent * sinf(p);
            add(tilt, V{});
            if (!clap)
                add(tilt * .62f, tilt * .93f);
            if (refine) {
                add(V{}, tilt * 1.5f);
                add(tilt * .8f, -tilt * .95f);
                add(tilt + axis * .6f, V{});
                add(tilt - axis * .6f, V{});
            }
        }
        if (!clap) {
            add(axis, V{});
            add(-axis, V{});
        }
        float best = 100;
        V bestU = u, bestV = v;
        for (float size : {.008f, .018f, .032f, .052f, .079f, .118f, .166f, .225f, .306f, .41f}) {
            for (auto [a, b] : dirs) {
                V x = u + a * size, y = v + b * size;
                float cost = length_squared(x) + length_squared(y) * .6f;
                if (clap)
                    cost += 45 * length_squared(simd_cross(simd_mul(upper, x), axis));
                if (prevSize > .003)
                    cost += .65f * (length_squared(x - old) + length_squared(y - oldF));
                if (refine)
                    cost += 3 * (length_squared(x - u) + length_squared(y - v));
                if (cost >= best || length(x) > .48f || length(y) > .42f || overlap(x, y))
                    continue;
                best = cost;
                bestU = x;
                bestV = y;
            }
            if (best < 50)
                break;
        }
        if (best < 50) {
            u = bestU;
            v = bestV;
        }
    }
};
void smooth(vector<Frame> &frames) {
    const int n = frames.size();
    vector<Track> saved;
    for (auto &f : frames)
        saved.push_back(f.fix);
    for (int k = 0; k < n; k++)
        for (int i = 0; i < 4; i++) {
            V value{};
            float peak = 0;
            for (int offset = -10; offset <= 10; offset++) {
                V v = saved[std::clamp(k + offset, 0, n - 1)][i];
                float a = length(v);
                float envelope = std::max(0.f, a - .043f * abs(offset));
                if (envelope > 0) {
                    value += v * (envelope / a);
                    peak = std::max(peak, envelope);
                }
            }
            if (length(value) > .0001)
                frames[k].fix[i] = normalize(value) * peak;
        }
}
// Evaluate both arms together, so sleeves and shirt panels move with their joints.
void poseDressed(Frame &f, int parts = 5) {
    Mat fitted[81];
    for (int i = 0; i < 81; i++)
        fitted[i] = f.m[i];
    for (int side = 0; side < 2; side++) {
        Arm arm(f, side);
        arm.apply(f.fix[2 * side], f.fix[2 * side + 1]);
        for (int i = arm.base; i < arm.base + 23; i++)
            fitted[i] = arm.m[i];
    }
    for (int i = 0; i < parts; i++)
        mesh[i].pose(fitted, f.points.empty() ? nullptr : f.points.data(), f.seated);
}
int main(int argc, char **argv) {
    if (argc < 6 || atoi(argv[3]) <= 0)
        return 2;

    string folder = argv[1];
    FILE *in = fopen(argv[2], "rb");
    if (!in)
        return 2;
    for (auto &g : mesh)
        g.load(in);
    if (fread(bindWorld, sizeof(Mat), 80, in) != 80)
        abort();
    fclose(in);
    map<string, int> counts;
    for (const auto &file : filesystem::directory_iterator(folder + "/axes")) {
        if (file.path().extension() != ".bin")
            continue;
        auto stem = file.path().stem().string();
        auto pos = stem.rfind('#');
        if (pos == string::npos)
            continue;
        string name = stem.substr(0, pos);
        if (string(argv[5]).size() && (" " + string(argv[5]) + " ").find(" " + name + " ") == string::npos)
            continue;
        counts[name] = std::max(counts[name], 1 + stoi(stem.substr(pos + 1)));
    }
    int id = 0;
    for (auto &[name, n] : counts) {
        if (id++ % atoi(argv[3]) != atoi(argv[4]))
            continue;
        vector<Frame> frames(n);
        for (int k = 0; k < n; k++) {
            auto &f = frames[k];
            string suffix = "/" + name + "#" + to_string(k) + ".bin";
            FILE *src = fopen((folder + "/axes" + suffix).c_str(), "rb");
            if (!src || fread(f.m, 64, 80, src) != 80)
                abort();
            fclose(src);
            f.m[80] = f.m[1];
            src = fopen((folder + "/hem" + suffix).c_str(), "rb");
            if (src) {
                if (fread(f.m + 80, 64, 1, src) != 1)
                    abort();
                fclose(src);
            }
            f.seated = name == "SideSit";
            src = fopen((folder + "/frames" + suffix).c_str(), "rb");
            if (src) {
                read(src, f.points, 13707);
                fclose(src);
            }
        }
        if (argc > 6) {
            FILE *track = fopen((string(argv[6]) + "/" + name + ".bin").c_str(), "rb");
            for (int k = 0; k < n; k++) {
                auto &f = frames[k];
                if (track) {
                    int16_t packed[12];
                    if (fread(packed, sizeof(packed), 1, track) != 1)
                        abort();
                    for (int i = 0; i < 12; i++)
                        f.fix[i / 3][i % 3] = packed[i] * .0001f;
                }
                poseDressed(f);
                for (int arm = 3; arm < 5; arm++)
                    for (int part = 0; part < 3; part++) {
                        if (intersects(mesh[arm], 0, mesh[part], 0))
                            printf("%s %d %s %s\n", name.c_str(), k, arm == 3 ? "left" : "right",
                                   part == 0   ? "lower"
                                   : part == 1 ? "top"
                                               : "waist");
                    }
            }
            if (track) {
                if (fgetc(track) != EOF)
                    abort();
                fclose(track);
            }
            continue;
        }
        for (int pass = 0; pass < 2; pass++) {
            Track prev{};
            for (int k = 0; k < n; k++) {
                auto &f = frames[k];
                if (pass) {
                    bool needed = false;
                    for (auto v : f.fix)
                        needed |= length_squared(v) > 0;
                    if (!needed) {
                        prev = f.fix;
                        continue;
                    }
                }
                targets(f);
                for (int s = 0; s < 2; s++)
                    Arm(f, s).solve(prev, name == "Clap" || name == "Standing_Clap");
                prev = f.fix;
            }
            smooth(frames);
        }
        // Alternate the velocity constraint with geometric checks. Spread each
        // residual correction over adjacent frames using a raised cosine.
        vector<Track> checked(n);
        for (int iteration = 0; iteration < 18; iteration++) {
            for (int rep = 0; rep < 60; rep++) {
                for (int i = 0; i < 4; i++)
                    for (int k = 1; k < n; k++) {
                        V &a = frames[k - 1].fix[i], &b = frames[k].fix[i];
                        float rate = length(b - a);
                        float limit = iteration < 4 ? .056f : .064f;
                        if (rate > limit) {
                            V adjust = (b - a) * (.5f * (rate - limit) / rate);
                            a += adjust;
                            b -= adjust;
                        }
                    }
            }
            if (iteration == 17)
                break;
            for (int k = 0; k < n; k++) {
                auto &f = frames[k];
                bool affected = iteration == 0 && (f.needed[0] || f.needed[1]);
                for (int i = 0; i < 4; i++) {
                    auto &v = f.fix[i];
                    for (int axis = 0; axis < 3; axis++)
                        v[axis] = roundf(v[axis] * 10000.f) * .0001f;
                    affected |= length_squared(v - checked[k][i]) > 1e-10f;
                }
                checked[k] = f.fix;
                if (!affected)
                    continue;
                poseDressed(f, 3);
                auto old = f.fix;
                for (int side = 0; side < 2; side++) {
                    if (!f.needed[side] &&
                        length_squared(f.fix[2 * side]) + length_squared(f.fix[2 * side + 1]) < 1e-8f)
                        continue;
                    Arm(f, side).solve(frames[std::max(0, k - 1)].fix, name == "Clap", true);
                }
                for (int i = 0; i < 4; i++) {
                    V d = f.fix[i] - old[i];
                    float mag = length(d);
                    if (mag < 1.e-5f)
                        continue;
                    int radius = std::min(14, 1 + int(mag / (iteration < 3 ? .047f : .033f)));
                    for (int offset = -radius; offset <= radius; offset++) {
                        if (!offset || k + offset < 0 || k + offset >= n)
                            continue;
                        V &v = frames[k + offset].fix[i];
                        v += d * (.5f + .5f * cosf(M_PI * offset / (radius + 1)));
                        if (length(v) > .48f)
                            v = normalize(v) * .48f;
                    }
                }
            }
        }
        for (int k = 0; k < n; k++) {
            printf("%s %d", name.c_str(), k);
            for (auto v : frames[k].fix)
                for (int i = 0; i < 3; i++)
                    printf(" %d", (int)roundf(v[i] * 10000));
            puts("");
        }
        fflush(stdout);
    }
}
