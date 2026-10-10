// Offline reflection and cooked-asset investigation. Does not load or call the game.
using System.Reflection;
using CUE4Parse.FileProvider;
using CUE4Parse.MappingsProvider.Usmap;
using CUE4Parse.UE4.Objects.UObject;
using CUE4Parse.UE4.Versions;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

var flags = BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic;
var asm = typeof(DefaultFileProvider).Assembly;
if (args.Length == 3) {
    using var provider = new DefaultFileProvider(args[0], SearchOption.TopDirectoryOnly,
        new VersionContainer(EGame.GAME_Palworld), StringComparer.OrdinalIgnoreCase);
    provider.MappingsContainer = new FileUsmapTypeMappingsProvider(args[1]);
    provider.ReadShaderMaps = false;
    provider.ReadScriptData = true;
    provider.Initialize();
    provider.Mount();
    var paths = new[] {
        "/Game/Pal/Blueprint/System/BP_PalGameInstance",
        "/Game/Pal/Blueprint/UI/Title/WBP_TitleLocalWorldSelect",
        "/Game/Pal/Blueprint/UI/WBP_LoadingScreen_Transition"
    };
    var packages = new List<object>();
    foreach (var path in paths) {
        try {
            var package = provider.LoadPackage(path);
            var exports = package.GetExports().Select(e => {
                var dump = JObject.Parse(JsonConvert.SerializeObject(e));
                dump.Remove("ScriptBytecode");
                return new {
                    name = e.Name,
                    parser_type = e.GetType().FullName,
                    script_expression_count = e is UStruct s ? s.ScriptBytecode?.Length : null,
                    script_statements = e is UStruct b ? b.ScriptBytecode?.Select(x => new { offset = x.StatementIndex, expression = x }).ToArray() : null,
                    event_graph_call_offset = e is UFunction f ? f.EventGraphCallOffset : (int?) null,
                    event_graph_function = e is UFunction g ? g.EventGraphFunction : null,
                    cooked_export = dump
                };
            }).ToArray();
            packages.Add(new { path, loaded = true, exports });
            Console.WriteLine("Read " + path + ": " + exports.Length + " exports");
        } catch (Exception e) {
            packages.Add(new { path, loaded = false, error = e.ToString() });
            Console.WriteLine("Failed " + path + ": " + e.Message);
        }
    }
    File.WriteAllText(args[2], JsonConvert.SerializeObject(new {
        game_calls = 0, read_only_installed_game = true, local_game_package_directory = args[0],
        mounted_files = provider.Files.Count, packages
    }, Formatting.Indented));
    return;
}
var candidates = asm.GetTypes().Where(t =>
    t.Name is "UFunction" or "UStruct" or "UBlueprintGeneratedClass" or "UScriptStruct" or "KismetExpression" or "EX_Jump" or "EX_JumpIfNot"
    || t.Name is "IPackage" or "Package" or "IoPackage" or "AbstractFileProvider" or "DefaultFileProvider");
var rows = candidates.Select(t => new {
    type = t.FullName,
    base_type = t.BaseType?.FullName,
    fields = t.GetFields(flags).Select(x => new { name = x.Name, type = x.FieldType.FullName }).ToArray(),
    properties = t.GetProperties(flags).Select(x => new { name = x.Name, type = x.PropertyType.FullName }).ToArray(),
    methods = t.GetMethods(flags).Where(x => x.DeclaringType == t).Select(x => x.ToString()).ToArray()
}).ToArray();
Console.WriteLine(JsonConvert.SerializeObject(new { game_calls = 0, local_dll_metadata_only = true, types = rows }, Formatting.Indented));
