#include <amxmodx>
#include <amxmisc>
#include <cstrike>
#include <fakemeta>
#include <hamsandwich>
#include <nvault>

#define PLUGIN  "CS16 Skins & XP"
#define VERSION "1.0.0"
#define AUTHOR  "cs16-web"

#define MAX_SKINS 64
#define MAX_WEAPONS 7
#define XO_WEAPON 4
#define m_pPlayer 41

new const g_WeaponClass[MAX_WEAPONS][] = {
    "weapon_knife",
    "weapon_ak47",
    "weapon_m4a1",
    "weapon_awp",
    "weapon_deagle",
    "weapon_usp",
    "weapon_glock18"
}

new const g_WeaponShort[MAX_WEAPONS][] = {
    "knife",
    "ak47",
    "m4a1",
    "awp",
    "deagle",
    "usp",
    "glock18"
}

new const g_WeaponLabel[MAX_WEAPONS][] = {
    "Knife",
    "AK-47",
    "M4A1",
    "AWP",
    "Desert Eagle",
    "USP",
    "Glock-18"
}

new const g_WeaponCsw[MAX_WEAPONS] = {
    CSW_KNIFE,
    CSW_AK47,
    CSW_M4A1,
    CSW_AWP,
    CSW_DEAGLE,
    CSW_USP,
    CSW_GLOCK18
}

new g_SkinCount = 0
new g_SkinWeaponSlot[MAX_SKINS]
new g_SkinName[MAX_SKINS][48]
new g_SkinCost[MAX_SKINS]
new g_SkinVModel[MAX_SKINS][96]
new g_SkinPModel[MAX_SKINS][96]
new bool:g_SkinAvailable[MAX_SKINS]

new g_PlayerXP[33]
new g_PlayerEquipped[33][MAX_WEAPONS]
new g_MenuWeaponSlot[33]

new g_Vault = INVALID_HANDLE
new g_CvarKillXP
new g_CvarHsBonus
new g_CvarKnifeBonus
new g_CvarRoundWinXP

public plugin_precache()
{
    LoadSkinsConfig()
}

public plugin_init()
{
    register_plugin(PLUGIN, VERSION, AUTHOR)

    g_CvarKillXP = register_cvar("xp_per_kill", "10")
    g_CvarHsBonus = register_cvar("xp_headshot_bonus", "5")
    g_CvarKnifeBonus = register_cvar("xp_knife_bonus", "10")
    g_CvarRoundWinXP = register_cvar("xp_round_win", "15")

    register_clcmd("say /skins", "Cmd_Skins")
    register_clcmd("say /skin", "Cmd_Skins")
    register_clcmd("say !skins", "Cmd_Skins")
    register_clcmd("say_team /skins", "Cmd_Skins")

    register_clcmd("say /xp", "Cmd_XP")
    register_clcmd("say /rank", "Cmd_XP")
    register_clcmd("say_team /xp", "Cmd_XP")

    register_concmd("amx_givexp", "Cmd_GiveXP", ADMIN_RCON, "<name> <amount> - Grant XP to a player")

    register_event("DeathMsg", "Event_DeathMsg", "a")
    register_event("SendAudio", "Event_TerWin", "a", "2&%!MRAD_terwin")
    register_event("SendAudio", "Event_CtWin", "a", "2&%!MRAD_ctwin")

    for (new i = 0; i < MAX_WEAPONS; i++)
    {
        RegisterHam(Ham_Item_Deploy, g_WeaponClass[i], "Fw_ItemDeploy_Post", 1)
    }

    g_Vault = nvault_open("cs16_skins_xp")
    if (g_Vault == INVALID_HANDLE)
    {
        log_amx("[SkinsXP] Warning: could not open nvault cs16_skins_xp")
    }
}

public plugin_end()
{
    if (g_Vault != INVALID_HANDLE)
    {
        nvault_close(g_Vault)
    }
}

public client_putinserver(id)
{
    g_PlayerXP[id] = 0
    for (new w = 0; w < MAX_WEAPONS; w++)
    {
        g_PlayerEquipped[id][w] = -1
    }
    LoadPlayerData(id)
}

public client_disconnected(id)
{
    SavePlayerData(id)
}

LoadSkinsConfig()
{
    new cfgDir[96], cfgFile[128]
    get_configsdir(cfgDir, charsmax(cfgDir))
    formatex(cfgFile, charsmax(cfgFile), "%s/skins.ini", cfgDir)

    if (!file_exists(cfgFile))
    {
        log_amx("[SkinsXP] skins.ini not found at %s", cfgFile)
        return
    }

    new fp = fopen(cfgFile, "rt")
    if (!fp) return

    new line[256]
    new wStr[24], sName[48], sCost[16], vModel[96], pModel[96]

    while (!feof(fp) && g_SkinCount < MAX_SKINS)
    {
        fgets(fp, line, charsmax(line))
        trim(line)
        if (!line[0] || line[0] == ';' || line[0] == '#' || (line[0] == '/' && line[1] == '/'))
        {
            continue
        }

        wStr[0] = 0
        sName[0] = 0
        sCost[0] = 0
        vModel[0] = 0
        pModel[0] = 0

        if (!ParseSkinLine(line, wStr, charsmax(wStr), sName, charsmax(sName), sCost, charsmax(sCost), vModel, charsmax(vModel), pModel, charsmax(pModel)))
        {
            continue
        }

        new slot = FindWeaponSlotByShort(wStr)
        if (slot == -1 || !vModel[0]) continue

        if (!file_exists(vModel, true))
        {
            log_amx("[SkinsXP] Skipping missing model: %s", vModel)
            continue
        }

        precache_model(vModel)

        if (pModel[0] && file_exists(pModel, true))
        {
            precache_model(pModel)
        }
        else
        {
            pModel[0] = 0
        }

        new idx = g_SkinCount++
        g_SkinWeaponSlot[idx] = slot
        copy(g_SkinName[idx], charsmax(g_SkinName[]), sName)
        g_SkinCost[idx] = max(0, str_to_num(sCost))
        copy(g_SkinVModel[idx], charsmax(g_SkinVModel[]), vModel)
        copy(g_SkinPModel[idx], charsmax(g_SkinPModel[]), pModel)
        g_SkinAvailable[idx] = true
    }

    fclose(fp)
    log_amx("[SkinsXP] Loaded %d custom skin(s).", g_SkinCount)
}

bool:ParseSkinLine(const line[], wStr[], wLen, sName[], nLen, sCost[], cLen, vModel[], vLen, pModel[], pLen)
{
    new work[256], rest[256]
    copy(work, charsmax(work), line)

    if (contain(work, ";") == -1) return false
    strtok(work, wStr, wLen, rest, charsmax(rest), ';', 1)
    trim(wStr)

    if (contain(rest, ";") == -1) return false
    strtok(rest, sName, nLen, work, charsmax(work), ';', 1)
    trim(sName)

    if (contain(work, ";") == -1) return false
    strtok(work, sCost, cLen, rest, charsmax(rest), ';', 1)
    trim(sCost)

    if (contain(rest, ";") != -1)
    {
        strtok(rest, vModel, vLen, pModel, pLen, ';', 1)
        trim(vModel)
        trim(pModel)
    }
    else
    {
        copy(vModel, vLen, rest)
        trim(vModel)
        pModel[0] = 0
    }

    return true
}

FindWeaponSlotByShort(const wShort[])
{
    for (new i = 0; i < MAX_WEAPONS; i++)
    {
        if (equali(wShort, g_WeaponShort[i])) return i
    }
    return -1
}

FindWeaponSlotByCsw(csw)
{
    for (new i = 0; i < MAX_WEAPONS; i++)
    {
        if (g_WeaponCsw[i] == csw) return i
    }
    return -1
}

GetPlayerKey(id, key[], len)
{
    get_user_name(id, key, len)
    strtolower(key)
}

LoadPlayerData(id)
{
    if (g_Vault == INVALID_HANDLE) return

    new key[64], data[128]
    GetPlayerKey(id, key, charsmax(key))

    if (!nvault_get(g_Vault, key, data, charsmax(data))) return

    new xpStr[16], rest[112]
    strtok(data, xpStr, charsmax(xpStr), rest, charsmax(rest), ':', 1)
    g_PlayerXP[id] = max(0, str_to_num(xpStr))

    for (new w = 0; w < MAX_WEAPONS && rest[0]; w++)
    {
        new item[16], nextRest[112]
        if (contain(rest, ",") != -1)
        {
            strtok(rest, item, charsmax(item), nextRest, charsmax(nextRest), ',', 1)
            copy(rest, charsmax(rest), nextRest)
        }
        else
        {
            copy(item, charsmax(item), rest)
            rest[0] = 0
        }

        new skinIdx = str_to_num(item)
        if (skinIdx >= 0 && skinIdx < g_SkinCount && g_SkinAvailable[skinIdx] && g_SkinWeaponSlot[skinIdx] == w && g_PlayerXP[id] >= g_SkinCost[skinIdx])
        {
            g_PlayerEquipped[id][w] = skinIdx
        }
        else
        {
            g_PlayerEquipped[id][w] = -1
        }
    }
}

SavePlayerData(id)
{
    if (g_Vault == INVALID_HANDLE) return

    new key[64], data[128], pos
    GetPlayerKey(id, key, charsmax(key))
    pos = formatex(data, charsmax(data), "%d:", g_PlayerXP[id])

    for (new w = 0; w < MAX_WEAPONS; w++)
    {
        pos += formatex(data[pos], charsmax(data) - pos, "%s%d", (w > 0) ? "," : "", g_PlayerEquipped[id][w])
    }

    nvault_set(g_Vault, key, data)
}

GetRankInfo(xp, out[], len, &nextXp)
{
    if (xp >= 1000)      { copy(out, len, "Lenda");    nextXp = 0; }
    else if (xp >= 600)  { copy(out, len, "General");  nextXp = 1000; }
    else if (xp >= 350)  { copy(out, len, "Coronel");  nextXp = 600; }
    else if (xp >= 200)  { copy(out, len, "Capitao");  nextXp = 350; }
    else if (xp >= 100)  { copy(out, len, "Sargento"); nextXp = 200; }
    else if (xp >= 40)   { copy(out, len, "Cabo");     nextXp = 100; }
    else                 { copy(out, len, "Recruta");  nextXp = 40; }
}

AddPlayerXP(id, gained, const prefix[])
{
    if (gained <= 0) return

    new oldXp = g_PlayerXP[id]
    new newXp = oldXp + gained
    g_PlayerXP[id] = newXp
    SavePlayerData(id)

    new oldRank[24], newRank[24], dummyNext
    GetRankInfo(oldXp, oldRank, charsmax(oldRank), dummyNext)
    GetRankInfo(newXp, newRank, charsmax(newRank), dummyNext)

    client_print(id, print_chat, "[SkinsXP] %s+%d XP (Total: %d XP)", prefix, gained, newXp)

    if (!equal(oldRank, newRank))
    {
        new name[32]
        get_user_name(id, name, charsmax(name))
        client_print(0, print_chat, "[SkinsXP] LEVEL UP! %s alcancou o rank %s (%d XP)!", name, newRank, newXp)
    }

    for (new i = 0; i < g_SkinCount; i++)
    {
        if (g_SkinAvailable[i] && g_SkinCost[i] > oldXp && g_SkinCost[i] <= newXp)
        {
            client_print(id, print_chat, "[SkinsXP] Nova skin desbloqueada: %s! Digite /skins para equipar.", g_SkinName[i])
        }
    }
}

public Event_DeathMsg()
{
    new attacker = read_data(1)
    new victim = read_data(2)
    new headshot = read_data(3)

    if (!attacker || attacker == victim || !is_user_connected(attacker) || !is_user_connected(victim))
    {
        return
    }
    if (cs_get_user_team(attacker) == cs_get_user_team(victim))
    {
        return
    }

    new weapon[24]
    read_data(4, weapon, charsmax(weapon))

    new gained = get_pcvar_num(g_CvarKillXP)
    if (headshot) gained += get_pcvar_num(g_CvarHsBonus)
    if (equal(weapon, "knife")) gained += get_pcvar_num(g_CvarKnifeBonus)

    AddPlayerXP(attacker, gained, "")
}

public Event_TerWin()
{
    AwardTeamXP(CS_TEAM_T)
}

public Event_CtWin()
{
    AwardTeamXP(CS_TEAM_CT)
}

AwardTeamXP(CsTeams:winTeam)
{
    new bonus = get_pcvar_num(g_CvarRoundWinXP)
    if (bonus <= 0) return

    new players[32], num
    get_players(players, num, "ch")
    for (new i = 0; i < num; i++)
    {
        new id = players[i]
        if (cs_get_user_team(id) == winTeam)
        {
            AddPlayerXP(id, bonus, "Vitoria no round! ")
        }
    }
}

public Fw_ItemDeploy_Post(ent)
{
    if (!pev_valid(ent)) return HAM_IGNORED

    new id = get_pdata_cbase(ent, m_pPlayer, XO_WEAPON)
    if (!is_user_alive(id)) return HAM_IGNORED

    new csw = cs_get_weapon_id(ent)
    new slot = FindWeaponSlotByCsw(csw)
    if (slot == -1) return HAM_IGNORED

    new skinIdx = g_PlayerEquipped[id][slot]
    if (skinIdx < 0 || skinIdx >= g_SkinCount || !g_SkinAvailable[skinIdx]) return HAM_IGNORED
    if (g_PlayerXP[id] < g_SkinCost[skinIdx]) return HAM_IGNORED

    set_pev(id, pev_viewmodel2, g_SkinVModel[skinIdx])
    if (g_SkinPModel[skinIdx][0])
    {
        set_pev(id, pev_weaponmodel2, g_SkinPModel[skinIdx])
    }

    return HAM_IGNORED
}

public Cmd_XP(id)
{
    new rank[24], name[32], nextXp
    get_user_name(id, name, charsmax(name))
    GetRankInfo(g_PlayerXP[id], rank, charsmax(rank), nextXp)
    if (nextXp > 0)
    {
        client_print(id, print_chat, "[SkinsXP] %s | XP: %d/%d | Rank: %s (digite /skins)", name, g_PlayerXP[id], nextXp, rank)
    }
    else
    {
        client_print(id, print_chat, "[SkinsXP] %s | XP: %d (MAX) | Rank: %s (digite /skins)", name, g_PlayerXP[id], rank)
    }
    return PLUGIN_CONTINUE
}

public Cmd_GiveXP(id, level, cid)
{
    if (!cmd_access(id, level, cid, 3)) return PLUGIN_HANDLED

    new targetArg[32], amountArg[16]
    read_argv(1, targetArg, charsmax(targetArg))
    read_argv(2, amountArg, charsmax(amountArg))

    new target = cmd_target(id, targetArg, CMDTARGET_ALLOW_SELF)
    if (!target) return PLUGIN_HANDLED

    new amount = str_to_num(amountArg)
    g_PlayerXP[target] = max(0, g_PlayerXP[target] + amount)
    SavePlayerData(target)

    new targetName[32]
    get_user_name(target, targetName, charsmax(targetName))
    console_print(id, "[SkinsXP] %s now has %d XP.", targetName, g_PlayerXP[target])
    client_print(target, print_chat, "[SkinsXP] Admin updated your XP: %d XP", g_PlayerXP[target])
    return PLUGIN_HANDLED
}

public Cmd_Skins(id)
{
    if (g_SkinCount == 0)
    {
        client_print(id, print_chat, "[SkinsXP] No custom skins loaded yet. (Your XP: %d)", g_PlayerXP[id])
        return PLUGIN_HANDLED
    }

    new title[64]
    formatex(title, charsmax(title), "Skins Menu (XP: %d)", g_PlayerXP[id])
    new menu = menu_create(title, "Menu_WeaponSelect")

    for (new w = 0; w < MAX_WEAPONS; w++)
    {
        new count = CountSkinsForSlot(w)
        if (count == 0) continue

        new itemText[48], info[8]
        formatex(itemText, charsmax(itemText), "%s (%d)", g_WeaponLabel[w], count)
        num_to_str(w, info, charsmax(info))
        menu_additem(menu, itemText, info)
    }

    menu_setprop(menu, MPROP_EXIT, MEXIT_ALL)
    menu_display(id, menu, 0)
    return PLUGIN_HANDLED
}

CountSkinsForSlot(slot)
{
    new count = 0
    for (new i = 0; i < g_SkinCount; i++)
    {
        if (g_SkinAvailable[i] && g_SkinWeaponSlot[i] == slot) count++
    }
    return count
}

public Menu_WeaponSelect(id, menu, item)
{
    if (item == MENU_EXIT)
    {
        menu_destroy(menu)
        return PLUGIN_HANDLED
    }

    new info[8], access, callback
    menu_item_getinfo(menu, item, access, info, charsmax(info), _, _, callback)
    menu_destroy(menu)

    new slot = str_to_num(info)
    if (slot < 0 || slot >= MAX_WEAPONS) return PLUGIN_HANDLED

    g_MenuWeaponSlot[id] = slot
    ShowSkinListMenu(id, slot)
    return PLUGIN_HANDLED
}

ShowSkinListMenu(id, slot)
{
    new title[80]
    formatex(title, charsmax(title), "%s Skins (XP: %d)", g_WeaponLabel[slot], g_PlayerXP[id])
    new menu = menu_create(title, "Menu_SkinSelect")

    new defLabel[48]
    formatex(defLabel, charsmax(defLabel), "%sDefault", (g_PlayerEquipped[id][slot] == -1) ? "[Equipped] " : "")
    menu_additem(menu, defLabel, "-1")

    for (new i = 0; i < g_SkinCount; i++)
    {
        if (!g_SkinAvailable[i] || g_SkinWeaponSlot[i] != slot) continue

        new label[96], info[8]
        if (g_PlayerEquipped[id][slot] == i)
        {
            formatex(label, charsmax(label), "[Equipped] %s", g_SkinName[i])
        }
        else if (g_PlayerXP[id] >= g_SkinCost[i])
        {
            formatex(label, charsmax(label), "%s (Unlocked)", g_SkinName[i])
        }
        else
        {
            formatex(label, charsmax(label), "%s (Needs %d XP)", g_SkinName[i], g_SkinCost[i])
        }

        num_to_str(i, info, charsmax(info))
        menu_additem(menu, label, info)
    }

    menu_setprop(menu, MPROP_EXIT, MEXIT_ALL)
    menu_display(id, menu, 0)
}

public Menu_SkinSelect(id, menu, item)
{
    if (item == MENU_EXIT)
    {
        menu_destroy(menu)
        return PLUGIN_HANDLED
    }

    new info[8], access, callback
    menu_item_getinfo(menu, item, access, info, charsmax(info), _, _, callback)
    menu_destroy(menu)

    new slot = g_MenuWeaponSlot[id]
    new choice = str_to_num(info)

    if (choice == -1)
    {
        g_PlayerEquipped[id][slot] = -1
        SavePlayerData(id)
        client_print(id, print_chat, "[SkinsXP] %s reset to default skin (next draw/weapon switch).", g_WeaponLabel[slot])
        return PLUGIN_HANDLED
    }

    if (choice < 0 || choice >= g_SkinCount || !g_SkinAvailable[choice]) return PLUGIN_HANDLED

    if (g_PlayerXP[id] < g_SkinCost[choice])
    {
        client_print(id, print_chat, "[SkinsXP] You need %d XP for %s (you have %d XP).", g_SkinCost[choice], g_SkinName[choice], g_PlayerXP[id])
        ShowSkinListMenu(id, slot)
        return PLUGIN_HANDLED
    }

    g_PlayerEquipped[id][slot] = choice
    SavePlayerData(id)
    client_print(id, print_chat, "[SkinsXP] Equipped %s!", g_SkinName[choice])

    if (is_user_alive(id) && get_user_weapon(id) == g_WeaponCsw[slot])
    {
        set_pev(id, pev_viewmodel2, g_SkinVModel[choice])
        if (g_SkinPModel[choice][0])
        {
            set_pev(id, pev_weaponmodel2, g_SkinPModel[choice])
        }
    }

    return PLUGIN_HANDLED
}
