"""Import selected normal Mac software offline; never import accounts or worlds."""
import hashlib
import json
import os
import re
import shutil
import tempfile
import uuid
import zipfile
from pathlib import Path

from installer.core import atomic_json, fail, read_json, safe_rel


MINECRAFT = '26.3'
LOADER = '0.19.5'
PROFILE = 'fabric-loader-' + LOADER + '-' + MINECRAFT
# Only dependency metadata is embedded. No Minecraft/Fabric/JDK binaries or assets.
PIN_SOURCES = {'mojang_minecraft_info.json': '9a7b39dae3b9c8d30006b650e357aae220629b7852fa0fc7221db7a8646bd5e4',
 'fabric-client-profile.json': 'b27c9df890db1e323d8d94d33cde078fe7f2ea4ff74eaea205f3ed9ba89248e8',
 'dependency-catalog.json': '58827f36413aba3d313db6367c497cc1ce2f1b022dca0f362d5f63a1947efa4e'}
LIBRARIES = (('at/yawk/lz4/lz4-java/1.10.1/lz4-java-1.10.1.jar', 'f541d7f910fe3d76f38f799c507c48cc81b12ecb', 910232),
 ('ca/weblite/java-objc-bridge/1.1/java-objc-bridge-1.1.jar',
  '1227f9e0666314f9de41477e3ec277e542ed7f7b',
  1330045),
 ('com/azure/azure-json/1.4.0/azure-json-1.4.0.jar', 'fcc1d354dbc3e0300e5276b1bf124d0247799cd8', 325945),
 ('com/github/oshi/oshi-core/6.9.0/oshi-core-6.9.0.jar', '03224870731860cfcd7744581a05b559e94291e7', 1022125),
 ('com/google/code/gson/gson/2.14.0/gson-2.14.0.jar', 'efc0e34ede4e3204eaefb84a00e55e8c86634382', 313604),
 ('com/google/guava/failureaccess/1.0.3/failureaccess-1.0.3.jar',
  'aeaffd00d57023a2c947393ed251f0354f0985fc',
  10763),
 ('com/google/guava/guava/33.6.0-jre/guava-33.6.0-jre.jar',
  'c376b13067cc99a5774403530953f7b05a91e218',
  3064793),
 ('com/ibm/icu/icu4j/78.3/icu4j-78.3.jar', '6a851a53bb1f25689fc418dcc8935b0d93580adf', 15156073),
 ('com/microsoft/azure/msal4j/1.24.1/msal4j-1.24.1.jar', 'c233f2d047b9755f7041adf21a858c680e4c9242', 396486),
 ('com/mojang/authlib/10.0.77/authlib-10.0.77.jar', 'add8754cda96cf0cd840441632875648836f8a71', 152645),
 ('com/mojang/blocklist/1.0.10/blocklist-1.0.10.jar', '5c685c5ffa94c4cd39496c7184c1d122e515ecef', 964),
 ('com/mojang/brigadier/1.3.11/brigadier-1.3.11.jar', '3373d1e7bf00c8b99bed1ea4efb8c47344e4a887', 80151),
 ('com/mojang/datafixerupper/10.0.21/datafixerupper-10.0.21.jar',
  'b6b2ae770c02e0c1eb90f9985b151e9085a38d0b',
  753612),
 ('com/mojang/jtracy/1.14.38/jtracy-1.14.38.jar', 'cc2ad81342001b4281c305a298d7f50332354058', 14292),
 ('com/mojang/jtracy/1.14.38/jtracy-1.14.38-natives-macos.jar',
  '5ef8d24352733e915e35e8c39efb099520bcabcf',
  228428),
 ('com/mojang/jtracy/1.14.38/jtracy-1.14.38-natives-macos-arm64.jar',
  'e5cad241e2c018c39d2b5e767e201ead40f93309',
  230827),
 ('com/mojang/logging/1.7.12/logging-1.7.12.jar', '351cea64a5233361327d8d54c44277041beed97f', 19540),
 ('com/mojang/patchy/2.2.10/patchy-2.2.10.jar', 'da05971b07cbb379d002cf7eaec6a2048211fefc', 4439),
 ('com/mojang/text2speech/1.19.12/text2speech-1.19.12.jar',
  '2e517a75c79d34d32de2b5d68422150836c2133e',
  14009),
 ('commons-codec/commons-codec/1.22.0/commons-codec-1.22.0.jar',
  '6b3eb4beb7058c2a638f5f17bcb388649fd339dd',
  420480),
 ('commons-io/commons-io/2.20.0/commons-io-2.20.0.jar', '36f3474daec2849c149e877614e7f979b2082cd2', 563971),
 ('io/netty/netty-buffer/4.2.16.Final/netty-buffer-4.2.16.Final.jar',
  '05397ef65dcb60670e0e0dba4854522873af3070',
  378032),
 ('io/netty/netty-codec-base/4.2.16.Final/netty-codec-base-4.2.16.Final.jar',
  '01a01d45a9efc228c6d747525848b065e0656b5f',
  155355),
 ('io/netty/netty-codec-compression/4.2.16.Final/netty-codec-compression-4.2.16.Final.jar',
  'bdbbcfcdbe217b95c14a04df4fc5d31213d5c27c',
  183349),
 ('io/netty/netty-codec-http/4.2.16.Final/netty-codec-http-4.2.16.Final.jar',
  'b5e0715df90047ee5a0138c8f704f43c751009e4',
  678387),
 ('io/netty/netty-common/4.2.16.Final/netty-common-4.2.16.Final.jar',
  'c2bc7fa5acfa2afc777e944d84f0aa65559cc81e',
  819965),
 ('io/netty/netty-handler/4.2.16.Final/netty-handler-4.2.16.Final.jar',
  'cc82873ae4b6d14effe480740ad838de09add70d',
  587814),
 ('io/netty/netty-resolver/4.2.16.Final/netty-resolver-4.2.16.Final.jar',
  'fcea6d64273b59ab9127b68c16ae98af34642139',
  32975),
 ('io/netty/netty-transport-classes-epoll/4.2.16.Final/netty-transport-classes-epoll-4.2.16.Final.jar',
  'cf90c7b892e284ba9f1545dce170168369b3b9d6',
  159935),
 ('io/netty/netty-transport-classes-kqueue/4.2.16.Final/netty-transport-classes-kqueue-4.2.16.Final.jar',
  '0fa2bcf8c71626510f6fae173f78182117b70f7a',
  116819),
 ('io/netty/netty-transport-native-kqueue/4.2.16.Final/netty-transport-native-kqueue-4.2.16.Final-osx-aarch_64.jar',
  'ddb942cad6c0e978caa2215757512b36c5ffacec',
  27482),
 ('io/netty/netty-transport-native-kqueue/4.2.16.Final/netty-transport-native-kqueue-4.2.16.Final-osx-x86_64.jar',
  'dd9d41b06355a6a1815d902ee087a693aab83755',
  26737),
 ('io/netty/netty-transport-native-unix-common/4.2.16.Final/netty-transport-native-unix-common-4.2.16.Final.jar',
  '3cf32390f1b80af890ac44aa0698c2ff58c2a4d7',
  46877),
 ('io/netty/netty-transport/4.2.16.Final/netty-transport-4.2.16.Final.jar',
  'ae87a3bec51d503475a19fbd718bf777f2fc06c6',
  549855),
 ('it/unimi/dsi/fastutil/8.5.18/fastutil-8.5.18.jar', 'a6cff377eecc19c2037bf31568a6d7106b50ba1f', 23965563),
 ('net/java/dev/jna/jna-platform/5.17.0/jna-platform-5.17.0.jar',
  'a4934c44d25a9d8c2ddf4203affd20330cb3426f',
  1378617),
 ('net/java/dev/jna/jna/5.17.0/jna-5.17.0.jar', '33d12735bef894440780fce64f9758d420c7bae2', 2002589),
 ('net/sf/jopt-simple/jopt-simple/5.0.4/jopt-simple-5.0.4.jar',
  '4fdac2fbe92dfad86aa6e9301736f6b4342a3f5c',
  78146),
 ('org/apache/commons/commons-compress/1.28.0/commons-compress-1.28.0.jar',
  'e482f2c7a88dac3c497e96aa420b6a769f59c8d7',
  1117221),
 ('org/apache/commons/commons-lang3/3.20.0/commons-lang3-3.20.0.jar',
  '65897b3e5731220962e659e001904af3c3cbeba9',
  713862),
 ('org/apache/logging/log4j/log4j-api/2.26.0/log4j-api-2.26.0.jar',
  'ad52af0ecf054a7e3f275a2e180ee06d9c490951',
  351126),
 ('org/apache/logging/log4j/log4j-core/2.26.0/log4j-core-2.26.0.jar',
  'd267ca60b27ddb075e0b4e75e7875859717bf85f',
  2015101),
 ('org/apache/logging/log4j/log4j-slf4j2-impl/2.26.0/log4j-slf4j2-impl-2.26.0.jar',
  '668c0f0e813d83f00a7182533aa658ec7e7a0a0d',
  30211),
 ('org/jcraft/jorbis/0.0.17/jorbis-0.0.17.jar', '8872d22b293e8f5d7d56ff92be966e6dc28ebdc6', 99701),
 ('org/joml/joml/1.10.9/joml-1.10.9.jar', '438e036486bad66b189bff385dd07dea4f74a146', 814581),
 ('org/jspecify/jspecify/1.0.0/jspecify-1.0.0.jar', '7425a601c1c7ec76645a78d22b8c6a627edee507', 3819),
 ('org/lwjgl/lwjgl-freetype/3.4.3/lwjgl-freetype-3.4.3.jar',
  'd2b12961d44f92860fb1ab501f9c69b7a2975236',
  468438),
 ('org/lwjgl/lwjgl-freetype/3.4.3/lwjgl-freetype-3.4.3-natives-macos.jar',
  '6787804906997dcc4f22c99f0235f0f07bdd2559',
  1180849),
 ('org/lwjgl/lwjgl-freetype/3.4.3/lwjgl-freetype-3.4.3-natives-macos-arm64.jar',
  '2b6c33ec08fe2950de44bd40f6f3ff45ffa2e53e',
  1088629),
 ('org/lwjgl/lwjgl-jemalloc/3.4.3/lwjgl-jemalloc-3.4.3.jar',
  '350f317eaf5295b1e53f6664ef5fdeeaaa7dcbf0',
  48061),
 ('org/lwjgl/lwjgl-jemalloc/3.4.3/lwjgl-jemalloc-3.4.3-natives-macos.jar',
  'ea839adbed91b7423f7e0cbe7dfaabcb922f1a64',
  146288),
 ('org/lwjgl/lwjgl-jemalloc/3.4.3/lwjgl-jemalloc-3.4.3-natives-macos-arm64.jar',
  'e3b0e4bb74f9ff9c9165638cebe8efb49af3d599',
  136030),
 ('org/lwjgl/lwjgl-openal/3.4.3/lwjgl-openal-3.4.3.jar', '32b52cda5af6937a4e4bd321bdb83082025cb332', 154573),
 ('org/lwjgl/lwjgl-openal/3.4.3/lwjgl-openal-3.4.3-natives-macos.jar',
  '7aaf1d333ee024867c7a55790d568f1435d9c3f2',
  689297),
 ('org/lwjgl/lwjgl-openal/3.4.3/lwjgl-openal-3.4.3-natives-macos-arm64.jar',
  '12ab2b7de803ea315a56f39aebfcf148823ffe01',
  646627),
 ('org/lwjgl/lwjgl-opengl/3.4.3/lwjgl-opengl-3.4.3.jar', 'b81769ee48050f8c71e70839505f350bf9219d90', 953649),
 ('org/lwjgl/lwjgl-opengl/3.4.3/lwjgl-opengl-3.4.3-natives-macos.jar',
  'fa2d57d9983c89503ee63d6d508f87c25e40a1cd',
  54960),
 ('org/lwjgl/lwjgl-opengl/3.4.3/lwjgl-opengl-3.4.3-natives-macos-arm64.jar',
  '102115f47189fbdaecce4f6e1bbff60f0435284b',
  43491),
 ('org/lwjgl/lwjgl-sdl/3.4.3/lwjgl-sdl-3.4.3.jar', 'c02146735d6ff70d070c73532b435e5c893a346b', 989769),
 ('org/lwjgl/lwjgl-sdl/3.4.3/lwjgl-sdl-3.4.3-natives-macos.jar',
  'ac6ff9cd41e8c819f69ea7c9569e58cfae3a7c75',
  1178217),
 ('org/lwjgl/lwjgl-sdl/3.4.3/lwjgl-sdl-3.4.3-natives-macos-arm64.jar',
  '9165eaef243de41f544decabda5553181667a44d',
  983982),
 ('org/lwjgl/lwjgl-shaderc/3.4.3/lwjgl-shaderc-3.4.3.jar',
  'ba9fbc8fc4d50b3e4b436cc958ddb4abdb05867c',
  153441),
 ('org/lwjgl/lwjgl-shaderc/3.4.3/lwjgl-shaderc-3.4.3-natives-macos.jar',
  'c3c180935dbc3fd2301c4195c1d0eb265537c836',
  2547039),
 ('org/lwjgl/lwjgl-shaderc/3.4.3/lwjgl-shaderc-3.4.3-natives-macos-arm64.jar',
  '89bf79fc7200f1fa73563c9ab25316723145b4ba',
  2293240),
 ('org/lwjgl/lwjgl-spvc/3.4.3/lwjgl-spvc-3.4.3.jar', '98e5b5ef5159100b26a169a9aed6c24e820e3eaa', 150189),
 ('org/lwjgl/lwjgl-spvc/3.4.3/lwjgl-spvc-3.4.3-natives-macos.jar',
  '82fd32526a143282a6fdc8d1f51cc95ea2e23f5a',
  1035398),
 ('org/lwjgl/lwjgl-spvc/3.4.3/lwjgl-spvc-3.4.3-natives-macos-arm64.jar',
  '4b8d46f798f3d5d5185450ce1125f99eb3bf62dd',
  973350),
 ('org/lwjgl/lwjgl-stb/3.4.3/lwjgl-stb-3.4.3.jar', 'cdce54785bd3758e44a81f345d6260774d921c78', 143041),
 ('org/lwjgl/lwjgl-stb/3.4.3/lwjgl-stb-3.4.3-natives-macos.jar',
  '3b4a6438e19f79f4a065f231731fcd37263e7296',
  221810),
 ('org/lwjgl/lwjgl-stb/3.4.3/lwjgl-stb-3.4.3-natives-macos-arm64.jar',
  'fbbcc42d384898287f92689e65c35e8969d820c0',
  191327),
 ('org/lwjgl/lwjgl-vma/3.4.3/lwjgl-vma-3.4.3.jar', '816a6ac87f1e447e5346ca0e7a1078353f51fbd6', 110265),
 ('org/lwjgl/lwjgl-vma/3.4.3/lwjgl-vma-3.4.3-natives-macos.jar',
  'cf46adfca6794642ed89658a28c13bdf58b87017',
  74414),
 ('org/lwjgl/lwjgl-vma/3.4.3/lwjgl-vma-3.4.3-natives-macos-arm64.jar',
  'cf3e7dec8869e955ba4d7cc47699823dd139a461',
  65971),
 ('org/lwjgl/lwjgl-vulkan/3.4.3/lwjgl-vulkan-3.4.3.jar', 'ffdaf1898192059f059d66f9fa37e3debcac10e0', 8866042),
 ('org/lwjgl/lwjgl-vulkan/3.4.3/lwjgl-vulkan-3.4.3-natives-macos.jar',
  '437e39098c91fe33d5e6683920fafe4a9fafd27a',
  1483125),
 ('org/lwjgl/lwjgl-vulkan/3.4.3/lwjgl-vulkan-3.4.3-natives-macos-arm64.jar',
  '5793efc9c640ee0a615f5e45d42eeec686e12704',
  1381890),
 ('org/lwjgl/lwjgl/3.4.3/lwjgl-3.4.3.jar', '7ab5265a73d8a959ed62332d546536ae6be2f0d5', 1255440),
 ('org/lwjgl/lwjgl/3.4.3/lwjgl-3.4.3-natives-macos.jar', 'ca43c26e86ed9805f3b3e2ffdb9ccb965aabd083', 84421),
 ('org/lwjgl/lwjgl/3.4.3/lwjgl-3.4.3-natives-macos-arm64.jar',
  '9e41227b9e0aca9510f3196d45b3c6dd4048bd78',
  54330),
 ('org/slf4j/slf4j-api/2.0.17/slf4j-api-2.0.17.jar', 'd9e58ac9c7779ba3bf8142aff6c830617a7fe60f', 69908),
 ('org/ow2/asm/asm/9.10.1/asm-9.10.1.jar', 'ada2141c0cc52ee8f5c48cd5fa4ce0e794f22236', 126151),
 ('org/ow2/asm/asm-analysis/9.10.1/asm-analysis-9.10.1.jar',
  '8d49f14d51f632cb1d87c88d1ceaf50db0d8af1b',
  35140),
 ('org/ow2/asm/asm-commons/9.10.1/asm-commons-9.10.1.jar', '4229e4c55fd8e01c23f9fe9884075cc628aacc50', 74840),
 ('org/ow2/asm/asm-tree/9.10.1/asm-tree-9.10.1.jar', 'e244332a17564c1d1572449399a842de35881be2', 51958),
 ('org/ow2/asm/asm-util/9.10.1/asm-util-9.10.1.jar', '7bb9d450e8d4cbf9f9e04096c44bbfe7fba80b15', 95628),
 ('net/fabricmc/sponge-mixin/0.17.4+mixin.0.8.7/sponge-mixin-0.17.4+mixin.0.8.7.jar',
  '5f66cc9f59b8efaa942155a3d5a30599bf6640dd',
  1539080),
 ('net/fabricmc/fabric-loader/0.19.5/fabric-loader-0.19.5.jar',
  'ff9e65cffca4a67f31523e1807fe0855940fcbfa',
  None))
CLIENT = {'sha1': 'e877b6a07acd633fb3bb475002175cec036e7b87', 'size': 41483720}
SERVER = {'sha1': '33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c', 'size': 62294556}
ASSET_INDEX = {'id': '34', 'sha1': 'abfaa525f923f807df8b4e4d29c1b5e3a104adbe', 'size': 597035}
FABRIC_API = {'relative': 'net/fabricmc/fabric-api/fabric-api/0.161.0+26.3/fabric-api-0.161.0+26.3.jar',
 'sha1': '53f9ee02c3702734d90520aa8c9719bf0e1c8d4f'}
FABRIC_JVM = ['-DFabricMcEmu= net.minecraft.client.main.Main ']


def _hash(path, algorithm='sha1'):
    result = hashlib.new(algorithm)
    with Path(path).open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            result.update(block)
    return result.hexdigest()


def _file(root, relative):
    safe_rel(relative)
    path = Path(root) / relative
    if not path.is_file() or not path.resolve().is_relative_to(Path(root).resolve()):
        fail('SOFTWARE_MISSING', '自己的正常软件安装缺少文件：' + str(path),
             '先通过正常 Minecraft/Fabric 安装准备 26.3、Fabric Loader 0.19.5 和本机 Mac 依赖，再选择该目录重试；本工具不联网。')
    return path


def _check(path, sha1, size=None):
    if (size is not None and path.stat().st_size != size) or _hash(path) != sha1:
        fail('SOFTWARE_HASH', '本地软件与本版依赖校验不符：' + str(path),
             '在自己的正常安装中修复对应版本后重新导入；保留当前目录，不跳过校验。')


def java_configuration(java_home):
    home = Path(java_home).expanduser().resolve()
    java = _file(home, 'bin/java')
    release = _file(home, 'release').read_text(encoding='utf-8')
    if not os.access(java, os.X_OK) or not re.search(r'^JAVA_VERSION="25(?:\.|\")', release, re.M):
        fail('JAVA_VERSION', '本版需要自己的可执行 Java 25：' + str(home),
             '选择本机 Mac Java 25 的 Contents/Home；不会执行 Java 或使用系统默认 Java。')
    if not re.search(r'^OS_NAME="(?:Darwin|Mac OS X)"$', release, re.M):
        fail('JAVA_PLATFORM', '请选择本机原生 Mac Java 25，不能使用 Windows/Linux JDK。')
    return str(home)


def _launcher_files(server):
    launcher = _file(server, 'fabric-server-launch.jar')
    try:
        with zipfile.ZipFile(launcher) as archive:
            text = archive.read('META-INF/MANIFEST.MF').decode('utf-8').replace('\r\n ', '').replace('\n ', '')
    except (OSError, KeyError, ValueError, zipfile.BadZipFile):
        fail('FABRIC_SERVER', '自己的 Fabric server launcher 不是有效的正式安装产物。')
    fields = dict(line.split(': ', 1) for line in text.splitlines() if ': ' in line)
    if fields.get('Main-Class') != 'net.fabricmc.loader.impl.launch.server.FabricServerLauncher':
        fail('FABRIC_SERVER', '请提供已完成安装的 Fabric ServerLauncher，而不是首次联网下载的包装器。',
             '在自己的新目录通过官方 Fabric Installer 正常安装 Minecraft 26.3 / Loader 0.19.5，再选择该 server 目录。')
    classpath = fields.get('Class-Path', '').split()
    expected = {'libraries/' + path for path, _, _ in LIBRARIES if path.startswith(('org/ow2/asm/', 'net/fabricmc/'))}
    if set(classpath) != expected or len(classpath) != len(expected):
        fail('FABRIC_SERVER_VERSION', '正式 Fabric server classpath 必须是本版 0.19.5 的七个原依赖。')
    files = [('fabric-server-launch.jar', launcher, _hash(launcher), launcher.stat().st_size)]
    pins = {'libraries/' + path: (sha1, size) for path, sha1, size in LIBRARIES}
    for relative in classpath:
        path = _file(server, relative)
        sha1, size = pins[relative]
        _check(path, sha1, size)
        files.append((relative, path, sha1, size))
    props = Path(server) / 'fabric-server-launcher.properties'
    if props.is_file():
        entries = [line.strip() for line in props.read_text(encoding='utf-8').splitlines()
                   if line.strip() and not line.lstrip().startswith(('#', '!'))]
        if entries != ['serverJar=server.jar']:
            fail('FABRIC_SERVER_CONFIG', '本版正式 Fabric server 必须使用同目录的 server.jar。')
    eula = _file(server, 'eula.txt')
    if not re.search(r'^\s*eula\s*=\s*true\s*$', eula.read_text(encoding='utf-8'), re.M | re.I):
        fail('MINECRAFT_EULA', '请先在自己的正常 server 安装中阅读并接受 Minecraft EULA。',
             '本工具只保留你已经作出的接受，不替你接受协议或启动服务器。')
    files.append(('eula.txt', eula, _hash(eula), eula.stat().st_size))
    return files


def _inputs(minecraft_dir, server_dir, java_home, fabric_api, mc_uuid, assets_dir=None):
    try:
        if str(uuid.UUID(mc_uuid)) != mc_uuid:
            raise ValueError()
    except (ValueError, TypeError, AttributeError):
        fail('MC_IDENTITY', '使用 resume 中自己的原 Minecraft 持久 UUID；不生成替代玩家。')
    client = Path(minecraft_dir).expanduser().resolve()
    server = Path(server_dir).expanduser().resolve()
    assets = Path(assets_dir).expanduser().resolve() if assets_dir is not None else client / 'assets'
    java = java_configuration(java_home)
    version = _file(client, 'versions/' + MINECRAFT + '/' + MINECRAFT + '.json')
    metadata = read_json(version)
    profile_path = _file(client, 'versions/' + PROFILE + '/' + PROFILE + '.json')
    profile = read_json(profile_path)
    if (not isinstance(metadata, dict) or not isinstance(profile, dict)
            or metadata.get('id') != MINECRAFT or not isinstance(metadata.get('javaVersion'), dict)
            or metadata['javaVersion'].get('majorVersion') != 25
            or profile.get('id') != PROFILE or profile.get('inheritsFrom') != MINECRAFT
            or profile.get('mainClass') != 'net.fabricmc.loader.impl.launch.knot.KnotClient'
            or not isinstance(profile.get('arguments'), dict)
            or profile.get('arguments', {}).get('jvm') != FABRIC_JVM):
        fail('MINECRAFT_VERSION', '选择自己的正式 Minecraft 26.3 / Fabric Loader 0.19.5 客户端安装。')
    files = [('client/versions/' + MINECRAFT + '/' + MINECRAFT + '.json', version, _hash(version), version.stat().st_size),
             ('client/versions/' + PROFILE + '/' + PROFILE + '.json', profile_path, _hash(profile_path), profile_path.stat().st_size)]
    jar = _file(client, 'versions/' + MINECRAFT + '/' + MINECRAFT + '.jar')
    _check(jar, CLIENT['sha1'], CLIENT['size'])
    files.append(('client/versions/' + MINECRAFT + '/' + MINECRAFT + '.jar', jar, CLIENT['sha1'], CLIENT['size']))
    for relative, sha1, size in LIBRARIES:
        path = _file(client, 'libraries/' + relative)
        _check(path, sha1, size)
        files.append(('client/libraries/' + relative, path, sha1, size))
    index = _file(assets, 'indexes/' + ASSET_INDEX['id'] + '.json')
    _check(index, ASSET_INDEX['sha1'], ASSET_INDEX['size'])
    objects = read_json(index).get('objects', {})
    if not isinstance(objects, dict) or not objects:
        fail('MINECRAFT_ASSETS', '自己的 Minecraft asset index 不完整。')
    files.append(('assets/indexes/' + ASSET_INDEX['id'] + '.json', index, ASSET_INDEX['sha1'], ASSET_INDEX['size']))
    unique = {}
    for obj in objects.values():
        if (not isinstance(obj, dict) or not re.fullmatch(r'[a-f0-9]{40}', str(obj.get('hash', '')))
                or type(obj.get('size')) is not int or obj['size'] < 0):
            fail('MINECRAFT_ASSETS', '自己的 Minecraft asset index 格式不完整。')
        if obj['hash'] in unique and unique[obj['hash']] != obj['size']:
            fail('MINECRAFT_ASSETS', 'Minecraft asset index 的重复对象大小不一致。')
        unique[obj['hash']] = obj['size']
    for sha1, size in sorted(unique.items()):
        relative = 'assets/objects/' + sha1[:2] + '/' + sha1
        path = _file(assets, 'objects/' + sha1[:2] + '/' + sha1)
        _check(path, sha1, size)
        files.append((relative, path, sha1, size))
    for relative, path, sha1, size in _launcher_files(server):
        files.append(('server/' + relative, path, sha1, size))
    server_jar = _file(server, 'server.jar')
    _check(server_jar, SERVER['sha1'], SERVER['size'])
    files.append(('server/server.jar', server_jar, SERVER['sha1'], SERVER['size']))
    api = Path(fabric_api).expanduser().resolve()
    if not api.is_file():
        fail('FABRIC_API_MISSING', '请选择自己的 Fabric API 0.161.0+26.3 模组文件。')
    _check(api, FABRIC_API['sha1'])
    name = Path(FABRIC_API['relative']).name
    for directory in ('mods', 'server/mods', 'players/' + mc_uuid + '/minecraft/mods'):
        files.append((directory + '/' + name, api, FABRIC_API['sha1'], None))
    plan = {'schema': 1, 'kind': 'palcraft-native-mac-software', 'minecraft': MINECRAFT,
            'fabric_loader': LOADER, 'java_home': java, 'java_major': 25, 'mc_uuid': mc_uuid,
            'libraries': [{'path': path, 'sha1': sha1, 'bytes': size} for path, sha1, size in LIBRARIES],
            'asset_index': ASSET_INDEX['id'], 'asset_objects': len(unique),
            'pin_sources': PIN_SOURCES, 'worlds_or_accounts_copied': False, 'network_used': False,
            'software_only': True, 'runtime_accepted': False}
    return client, server, assets, files, plan


def import_software(backend_root, minecraft_dir, server_dir, java_home, fabric_api, mc_uuid, dry_run=False, assets_dir=None):
    """Create one new software root from explicit local sources, with all pins checked."""
    target = Path(backend_root).expanduser().absolute()
    if target.exists() or target.is_symlink():
        fail('SOFTWARE_EXISTS', '软件导入只创建尚不存在的新 backend-root：' + str(target),
             '选择一个新目录；已有后端、世界和配置保持原样。')
    client, server, assets, files, plan = _inputs(minecraft_dir, server_dir, java_home, fabric_api, mc_uuid, assets_dir)
    for source in (client, server, assets, Path(plan['java_home'])):
        if target.resolve().is_relative_to(source) or source.is_relative_to(target.resolve()):
            fail('SOFTWARE_SCOPE', '新的软件根与所选源目录不能相互包含。')
    result = {'ok': True, 'dry_run': dry_run, 'backend_root': str(target),
              'plan': str(target / 'setup/mac-dependency-plan.json'), 'files': len(files),
              'required_bytes': sum(path.stat().st_size for _, path, _, _ in files),
              'java_home': plan['java_home'], 'mc_uuid': mc_uuid, 'worlds_or_accounts_copied': False,
              'network_used': False, 'processes_started': [], 'runtime_accepted': False}
    if dry_run:
        return result
    target.parent.mkdir(parents=True, exist_ok=True)
    if shutil.disk_usage(target.parent).free < result['required_bytes']:
        fail('DISK_SPACE', '软件导入目录的剩余空间不足。')
    # Reserve the new name exclusively; never replace somebody else's pre-existing directory.
    try:
        target.mkdir()
    except FileExistsError:
        fail('SOFTWARE_EXISTS', '导入期间目标目录已出现，未作覆盖。')
    reservation = target.stat()
    staging = None
    try:
        staging = Path(tempfile.mkdtemp(prefix='.palcraft-software-', dir=target.parent))
        for relative, source, sha1, size in files:
            destination = staging / relative
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, destination)
            _check(destination, sha1, size)
        (staging / 'server/fabric-server-launcher.properties').write_text('serverJar=server.jar\n', encoding='utf-8')
        (staging / 'server/server.properties').write_text(
            'server-ip=127.0.0.1\nserver-port=25567\nonline-mode=false\n'
            'enforce-secure-profile=false\nlevel-name=world\n', encoding='utf-8')
        atomic_json(staging / 'setup/mac-dependency-plan.json', plan)
        observed = target.stat()
        if (target.is_symlink() or (observed.st_dev, observed.st_ino) != (reservation.st_dev, reservation.st_ino)
                or list(target.iterdir())):
            fail('SOFTWARE_EXISTS', '导入期间目标目录内容已出现，未作覆盖。')
        os.rename(staging, target)
    finally:
        if staging is not None and staging.exists():
            shutil.rmtree(staging)
        if target.is_dir() and not target.is_symlink():
            observed = target.stat()
            if ((observed.st_dev, observed.st_ino) == (reservation.st_dev, reservation.st_ino)
                    and not list(target.iterdir())):
                target.rmdir()
    return result


def selected_java(backend_root, mc_uuid):
    """Use the player's explicit Java selection only for a new imported software plan."""
    path = Path(backend_root) / 'setup/mac-dependency-plan.json'
    if not path.is_file():
        return None
    plan = read_json(path)
    if not isinstance(plan, dict) or plan.get('kind') != 'palcraft-native-mac-software':
        return None
    if (plan.get('schema') != 1 or plan.get('minecraft') != MINECRAFT or plan.get('fabric_loader') != LOADER
            or plan.get('mc_uuid') != mc_uuid
            or plan.get('libraries') != [{'path': p, 'sha1': h, 'bytes': n} for p, h, n in LIBRARIES]):
        fail('SOFTWARE_PLAN', '本机软件计划与当前 Minecraft/Fabric 版本或自己的原 UUID 不匹配。',
             '用 software 入口从自己的正式安装重新导入到新目录，不编辑校验字段。')
    return java_configuration(plan.get('java_home', ''))


def installation_prerequisites(profile):
    """Validate the actual original generator's paths before the game-copy transaction."""
    root = Path(profile['standalone']['backend_root'])
    plan_path = root / 'setup/mac-dependency-plan.json'
    if not plan_path.is_file():
        fail('BACKEND_SOFTWARE_REQUIRED', '自己的 backend-root 尚未准备正常软件计划：' + str(plan_path),
             '先运行 install_standalone.py software，显式选择自己的 Minecraft/Fabric/Java 本地安装；详见 PLAYER-INSTALL.zh-CN.md。')
    plan = read_json(plan_path)
    rows = plan.get('libraries') if isinstance(plan, dict) else None
    if (not isinstance(rows, list) or any(not isinstance(row, dict) for row in rows)
            or any(not isinstance(row.get('path'), str) for row in rows)
            or len(rows) != len(LIBRARIES)
            or {row['path'] for row in rows} != {path for path, _, _ in LIBRARIES}):
        fail('SOFTWARE_PLAN', '软件计划必须包含本版原 Mac classpath 的完整 87 项依赖。',
             '使用本版 software 入口重新导入自己的正常安装到新目录；不能用空计划或开发 classpath。')
    identity = profile['connection']['identity']
    selected = selected_java(root, identity['mc_uuid'])
    java = selected or java_configuration(root / 'java/Contents/Home')
    for relative, sha1, size in LIBRARIES:
        _check(_file(root, 'client/libraries/' + relative), sha1, size)
    _check(_file(root, 'client/versions/' + MINECRAFT + '/' + MINECRAFT + '.jar'), CLIENT['sha1'], CLIENT['size'])
    _check(_file(root, 'server/server.jar'), SERVER['sha1'], SERVER['size'])
    _check(_file(root, 'assets/indexes/' + ASSET_INDEX['id'] + '.json'), ASSET_INDEX['sha1'], ASSET_INDEX['size'])
    _launcher_files(root / 'server')
    name = Path(FABRIC_API['relative']).name
    for directory in ('mods', 'server/mods', 'players/' + identity['mc_uuid'] + '/minecraft/mods'):
        _check(_file(root, directory + '/' + name), FABRIC_API['sha1'])
    profile_path = _file(root, 'client/versions/' + PROFILE + '/' + PROFILE + '.json')
    fabric = read_json(profile_path)
    if (not isinstance(fabric, dict) or fabric.get('id') != PROFILE or fabric.get('inheritsFrom') != MINECRAFT
            or fabric.get('mainClass') != 'net.fabricmc.loader.impl.launch.knot.KnotClient'
            or not isinstance(fabric.get('arguments'), dict)
            or fabric.get('arguments', {}).get('jvm') != FABRIC_JVM):
        fail('MINECRAFT_VERSION', '自己的 Fabric client profile 与本版正式入口不一致。')
    return {'ok': True, 'java_home': java, 'libraries': len(rows), 'minecraft': MINECRAFT,
            'fabric_loader': LOADER, 'network_used': False, 'processes_started': [], 'runtime_accepted': False}
