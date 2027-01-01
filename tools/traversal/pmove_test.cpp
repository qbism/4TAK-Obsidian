// Test-only game API adapter for an isolated 4TAKded instance. Delegate
// entity spawning and movement to the installed game DLL. Use server BSP
// traces, normal gravity and ordinary movement commands, without jumping.
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <fstream>
#include "bg_local.h"

static game_import_t gi;
static game_export_t *game;
static decltype(game->SpawnEntities) spawn;

static trace_t clip(const vec3_t &start, const vec3_t *mins, const vec3_t *maxs,
                    const vec3_t &end, contents_t mask)
{
    return gi.clip(game->edicts, start, mins, maxs, end, mask);
}

static void test_map(const char *name, const char *entities, const char *spot)
{
    spawn(name, entities, spot);
    std::ifstream input("route.txt");
    std::ofstream out("traversal.txt");
    pmove_t pm{};
    pm.trace = gi.trace;
    pm.pointcontents = gi.pointcontents;
    pm.clip = clip;
    pm.s.gravity = 800;
    pm.s.pm_type = PM_NORMAL;
    int count = 0;
    char command;
    float x,y,z;
    while (input >> command) {
        if (!(input >> x >> y >> z) || (command != 'S' && command != 'W') ||
            (!count && command != 'S')) {
            out << "Invalid waypoint" << std::endl;
            gi.AddCommandString("quit\n");
            return;
        }
        if (command == 'S') {
            pm.s.origin = {x,y,z+25};
            pm.s.velocity = {};
            pm.s.pm_flags = {};
            pm.groundentity = nullptr;
        }
        bool reached = false;
        for (int i = 0; i < 600; ++i) {
            const auto &p = pm.s.origin;
            const float dx=x-p.x, dy=y-p.y, dist=std::hypot(dx,dy);
            pm.cmd = {};
            pm.cmd.msec = 16;
            pm.cmd.angles[1] = std::atan2(dy,dx)*57.29578f;
            pm.cmd.forwardmove = std::min(145.f,dist*6);
            game->Pmove(&pm);
            if (dist < 5 && pm.groundentity && std::abs(p.z-z-24)<2) {
                reached = true;
                break;
            }
        }
        const auto &p = pm.s.origin;
        out << (reached ? "OK " : "BLOCKED ") << x << ' ' << y << ' ' << z
            << " at " << p.x << ' ' << p.y << ' ' << p.z << std::endl;
        if (!reached) {
            gi.AddCommandString("quit\n");
            return;
        }
        ++count;
    }
    if (count && input.eof()) out << "PASS " << count << std::endl;
    gi.AddCommandString("quit\n");
}

extern "C" __declspec(dllexport) game_export_t *GetGameAPI(game_import_t *imports)
{
    auto dll = LoadLibraryW(L".\\baseq2\\game_x64.dll");
    if (!dll) return nullptr;
    auto init = reinterpret_cast<decltype(&GetGameAPI)>(GetProcAddress(dll,"GetGameAPI"));
    if (!init) return nullptr;
    gi = *imports;
    game = init(imports);
    if (!game || game->apiversion != GAME_API_VERSION || !game->Pmove) return nullptr;
    spawn = game->SpawnEntities;
    game->SpawnEntities = test_map;
    return game;
}
