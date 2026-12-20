const fs = require("node:fs");
const { execFileSync } = require("node:child_process");

const manifest = require("../package.json");
const version = fs.readFileSync("wally.toml", "utf8").match(/^version = "(.+)"$/m)?.[1];
if (version !== manifest.version || !fs.readFileSync("src/shared/init.luau", "utf8").includes('Version = "' + version + '"')) {
    throw new Error("Version mismatch between package.json, wally.toml and Sylith.Version");
}

fs.mkdirSync("target", { recursive: true });
const suites = fs.readdirSync("tests").filter(name => name.endsWith(".spec.luau"));
const client = ["Framework", "InstanceBinding", "State", "Sylith"].map(name => name + ".spec.luau");
function runner(side, names) {
    const script = "Runner." + side + ".luau";
    fs.copyFileSync("tests/Runner.luau", "target/" + script);
    const tree = { $path: "target/" + script };
    for (const name of names) {
        tree[name.slice(0, -10)] = { $path: "tests/" + name };
    }
    return tree;
}
function fixtures(side) {
    return { $className: "Folder", components: { $className: "Folder", Health: { $path: "tests/fixtures/features/components/Health/" + side } } };
}

const project = {
    name: "SylithTests",
    tree: {
        $className: "DataModel",
        ReplicatedStorage: {
            Packages: { $path: "Packages", Sylith: { $path: "default.project.json" } },
            Shared: { $className: "Folder", features: fixtures("shared") }
        },
        ServerScriptService: {
            SylithServer: { $path: "src/server" },
            features: fixtures("server"),
            Tests: runner("server", suites)
        },
        StarterPlayer: { StarterPlayerScripts: { $className: "StarterPlayerScripts",
            features: fixtures("client"),
            Tests: runner("client", client)
        } }
    }
};
const path = "tests.project.json";
fs.writeFileSync(path, JSON.stringify(project, null, 2));
function run(command, ...args) {
    execFileSync(command, args, { stdio: "inherit" });
}
run("rojo", "sourcemap", path, "--include-non-scripts", "-o", "sourcemap.json");
if (process.argv.includes("--types")) {
    run("wally-package-types", "--sourcemap", "sourcemap.json", "Packages");
}
run("rojo", "build", path, "-o", "target/SylithTests.rbxlx");
