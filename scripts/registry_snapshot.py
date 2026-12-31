"""Static inventory for the Aurora registry. Run from the repository root."""
import argparse, hashlib, json, re
from pathlib import Path

def source(name):
    return Path("LilaShift", name + ".swift").read_text(encoding="utf8").replace("\r\n", "\n")

def strings(s):
    return re.findall(r'"([\w.:]+)"', s)

def cases(s):
    return [k.strip() for line in re.findall(r'^    case ([\w, ]+)$', s, re.M) for k in line.split(",")]

def mapping(s, quoted=False):
    result = {}
    for group, cat in re.findall(r'case ([^:]+):\s*return \.(\w+)', re.sub(r'//[^\n]*', '', s)):
        for key in (strings(group) if quoted else re.findall(r'\.(\w+)', group)):
            result[key] = cat
    return result

def inventory():
    reg = source("LilaShiftFeatureRegistry")
    catalog = source("FeatureCatalog")
    aliases = dict(re.findall(r'"([\w.]+)": "([\w.]+)"', reg.split("static let aliases:")[1].split("] = [")[1].split("]")[0]))
    items = reg.split("func category(for item:")[1].split("func risk(")[0]
    overrides, fallback = items.split("switch item.category")
    override, default = mapping(overrides, True), mapping(fallback)
    pages = re.findall(r'page\(id: "([\w.]+)", category: \.(\w+),.*?destination: \.(\w+)', catalog, re.S)
    assert len(pages) == catalog.count('page(id: "') > 75
    features = [[k, override.get(k, default[c]), d] for k, c, d in pages]
    dash = cases(source("DashboardV3").split("enum DashboardV3Destination")[1].split("var id:")[0])
    cats = mapping(reg.split("func category(for destination:")[1].split("enum LilaUsageStore")[0])
    features += [["dash."+k, cats[k], k] for k in dash]
    features += [list(row) for row in re.findall(r'features.append\(LilaFeature\(\s*id: "([\w.]+)",.*?category: \.(\w+),.*?routeID: "([\w.:]+)"', reg, re.S)]
    ids = {k for k, _, _ in features}
    assert len(ids) == len(features) and set(aliases.values()) <= ids and set(aliases) <= ids
    rules = source("LilaShiftDestination")
    routes = dict(re.findall(r'case "([\w.]+)": return \.(\w+)', rules))
    for part in ["DiagnosticPage", "DocumentPageID", "OfficialPage", "CreativePage"]:
        for k in cases(rules.split("enum Aurora"+part+":")[1].split("}")[0]):
            routes.setdefault("page."+k, part+"."+k)
    routes.update({"dash."+k: "dashboard."+k for k in dash})
    visible = ids - aliases.keys()
    assert not visible - routes.keys(), sorted(visible - routes.keys())
    home = [[k, strings(v.replace("signingID", '"home.signing"'))] for k,v in re.findall(
        r'Section\(id: "(\w+)".*?entryIDs: \[(.*?)\]', source("LilaShiftHomeView"), re.S)]
    tools = source("LilaShiftToolDirectory")
    groups = dict(re.findall(r'case \.(\w+):\s*return \[(.*?)\]', tools.split("private static let membership")[0], re.S))
    ordered = [[k, strings(groups[k])] for k in cases(tools.split("var id:")[0])]
    beauty = [[k, re.findall(r'BeautifyEntry\(id: "(.*?)", targetID: "(.*?)"', v)] for k,v in re.findall(
        r'BeautifyGroup\(id: "(\w+)".*?entries: \[(.*?)\]\)', source("BeautifyCenter"), re.S)]
    quick = strings(reg.split("static let defaultQuickActionIDs:")[1].split("= [")[1].split("]")[0])
    refs = {i for _, entries in home+ordered for i in entries} | {t for _, rows in beauty for _, t in rows} | set(quick)
    assert refs <= ids, sorted(refs-ids)
    assert len(home) >= 10 and len(beauty) == 6 and len(ordered) >= 12
    curated = list(dict.fromkeys(aliases.get(k,k) for _, keys in ordered for k in keys))
    glass = source("Facet/AppGlass/AppGlassCatalog")
    return dict(tabs=cases(reg.split("enum LilaCategory")[1].split("var id:")[0]), aliases=aliases,
                features=[dict(id=k, category=c, routeID=d, destination=routes[aliases.get(k,k)], visible=k in visible)
                          for k,c,d in features], catalog=pages, home=home, quick=quick, tools=ordered,
                defaultOrder=curated+sorted(visible-set(curated)), beauty=beauty,
                appGlass=re.findall(r'id: "(.*?)", name: ".*?", bundleID: "(.*?)"', glass),
                guards={k:hashlib.sha256(source("LilaShiftDestination" if k == "AuroraDestination" else k).encode()).hexdigest() for k in
                        ["PresetCatalog","HomeSorting","AuroraDestination","Facet/AppGlass/AppGlassCatalog"]})

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--record", action="store_true")
    args = parser.parse_args()
    snapshot = inventory()
    path = Path("tests/registry-60000033.json")
    data = json.dumps(snapshot, ensure_ascii=False, indent=2) + "\n"
    if args.record:
        with path.open("x", encoding="utf8", newline="\n") as f:
            f.write(data)
    else:
        assert data == path.read_text(encoding="utf8"), "Registry or routing changed"
    print(len(snapshot["features"]), "registrations,", len(snapshot["defaultOrder"]), "visible,",
          sum(len(v) for _,v in snapshot["beauty"]), "beauty entries")
