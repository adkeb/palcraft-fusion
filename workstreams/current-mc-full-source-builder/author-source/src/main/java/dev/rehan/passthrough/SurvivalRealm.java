package dev.rehan.passthrough;

import com.google.gson.JsonObject;
import com.mojang.serialization.Codec;
import com.mojang.serialization.codecs.RecordCodecBuilder;
import dev.rehan.passthrough.session.BridgeSessions;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import net.minecraft.core.BlockPos;
import net.minecraft.core.registries.Registries;
import net.minecraft.resources.Identifier;
import net.minecraft.resources.ResourceKey;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.PlayerSpawnFinder;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.entity.ai.village.VillageSiege;
import net.minecraft.world.entity.npc.CatSpawner;
import net.minecraft.world.entity.npc.wanderingtrader.WanderingTraderSpawner;
import net.minecraft.world.inventory.CraftingMenu;
import net.minecraft.world.level.CustomSpawner;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.dimension.LevelStem;
import net.minecraft.world.level.levelgen.PatrolSpawner;
import net.minecraft.world.level.levelgen.PhantomSpawner;
import net.minecraft.world.level.levelgen.WorldDimensions;
import net.minecraft.world.level.levelgen.WorldGenSettings;
import net.minecraft.world.level.levelgen.FlatLevelSource;
import net.minecraft.world.level.gamerules.GameRules;
import net.minecraft.world.level.portal.TeleportTransition;
import net.minecraft.world.level.saveddata.SavedData;
import net.minecraft.world.level.saveddata.SavedDataType;
import net.minecraft.world.phys.Vec3;

/** A real vanilla-generated level. The original avatar, inventories and travel authority remain the owners. */
public final class SurvivalRealm {
    public static final ResourceKey<Level> LEVEL = ResourceKey.create(Registries.DIMENSION,
        Identifier.parse("palcraft:survival_overworld"));
    private static final ResourceKey<LevelStem> STEM = ResourceKey.create(Registries.LEVEL_STEM, LEVEL.identifier());
    public static boolean enabled() { return Boolean.getBoolean("palcraft.survivalRealm.enabled") && !Boolean.getBoolean("palcraft.legacyStaticWorld"); }

    /** Called before levels are created. Existing generators and saved chunks are never replaced. */
    public static WorldGenSettings upgrade(MinecraftServer server, WorldGenSettings original) {
        if (!enabled()) return original;
        var registered = server.registryAccess().lookupOrThrow(Registries.LEVEL_STEM);
        var resource = registered.getOptional(STEM).orElseThrow(() ->
            new IllegalStateException("Normal survival dimension data is missing"));
        Map<ResourceKey<LevelStem>, LevelStem> dimensions = new HashMap<>(original.dimensions().dimensions());
        dimensions.putIfAbsent(STEM, resource);
        if (original.options().generateStructures() && dimensions.equals(original.dimensions().dimensions())) return original;
        WorldGenSettings upgraded = new WorldGenSettings(original.options().withStructures(true), new WorldDimensions(dimensions));
        server.getDataStorage().set(WorldGenSettings.TYPE, upgraded);
        return upgraded;
    }

    /** The same vanilla spawners as an ordinary Overworld, with separate resource-level trader state. */
    public static List<CustomSpawner> spawners() {
        CustomSpawner trader = new CustomSpawner() {
            private WanderingTraderSpawner delegate;
            public void tick(ServerLevel level, boolean spawnMonsters) {
                if (delegate == null) delegate = new WanderingTraderSpawner(level.getDataStorage());
                delegate.tick(level, spawnMonsters);
            }
        };
        return List.of(new PhantomSpawner(), new PatrolSpawner(), new CatSpawner(), new VillageSiege(), trader);
    }

    private record Position(String dimension, double x, double y, double z, float yaw, float pitch) {
        static final Codec<Position> CODEC = RecordCodecBuilder.create(i -> i.group(
            Codec.STRING.fieldOf("dimension").forGetter(Position::dimension),
            Codec.DOUBLE.fieldOf("x").forGetter(Position::x), Codec.DOUBLE.fieldOf("y").forGetter(Position::y),
            Codec.DOUBLE.fieldOf("z").forGetter(Position::z), Codec.FLOAT.fieldOf("yaw").forGetter(Position::yaw),
            Codec.FLOAT.fieldOf("pitch").forGetter(Position::pitch)).apply(i, Position::new));
        static Position capture(ServerPlayer p) {
            return new Position(p.level().dimension().identifier().toString(), p.getX(), p.getY(), p.getZ(), p.getYRot(), p.getXRot());
        }
        Vec3 at() { return new Vec3(x, y, z); }
        ServerLevel level(MinecraftServer s) {
            return s.getLevel(ResourceKey.create(Registries.DIMENSION, Identifier.parse(dimension)));
        }
    }
    private record Trip(Position home, Position resume, boolean active) {
        static final Codec<Trip> CODEC = RecordCodecBuilder.create(i -> i.group(
            Position.CODEC.fieldOf("home").forGetter(Trip::home), Position.CODEC.fieldOf("resume").forGetter(Trip::resume),
            Codec.BOOL.fieldOf("active").forGetter(Trip::active)).apply(i, Trip::new));
    }
    private static final class Homes extends SavedData {
        static final Codec<Homes> CODEC = RecordCodecBuilder.create(i -> i.group(
            Codec.unboundedMap(Codec.STRING, Trip.CODEC).fieldOf("trips").forGetter(h -> h.trips),
            Codec.BOOL.optionalFieldOf("normal_rules_migrated", false).forGetter(h -> h.rulesMigrated)
        ).apply(i, Homes::new));
        final Map<String, Trip> trips;
        boolean rulesMigrated;
        Homes() { trips = new HashMap<>(); }
        Homes(Map<String, Trip> trips, boolean rulesMigrated) { this.trips = new HashMap<>(trips); this.rulesMigrated = rulesMigrated; }
        void put(ServerPlayer p, Trip trip) { trips.put(p.getUUID().toString(), trip); setDirty(); }
    }
    private static final SavedDataType<Homes> HOMES = new SavedDataType<>(
        Identifier.parse("palcraft:survival_returns"), Homes::new, Homes.CODEC, null);
    private static Homes homes(MinecraftServer s) { return s.getDataStorage().computeIfAbsent(HOMES); }
    private static Trip trip(ServerPlayer p) { return homes(p.level().getServer()).trips.get(p.getUUID().toString()); }
    public static boolean active(ServerPlayer p) {
        Trip t = enabled() ? trip(p) : null;
        if (t != null && t.active && p.level().dimension() == Level.OVERWORLD) {
            // A valid original bed may end a resource trip through vanilla respawn.
            homes(p.level().getServer()).put(p, new Trip(t.home, t.resume, false));
            return false;
        }
        return t != null && t.active;
    }
    /** The existing server-only rollback restores its own captured trip flag, never a guest-selected flag. */
    public static void restoreTrip(ServerPlayer p, boolean active) {
        Trip t = enabled() ? trip(p) : null;
        if (t != null) homes(p.level().getServer()).put(p, new Trip(t.home, t.resume, active));
    }
    public static JsonObject status(ServerPlayer p) {
        JsonObject status = new JsonObject(); status.addProperty("enabled", enabled()); status.addProperty("active", active(p));
        return status;
    }

    public static void request(MinecraftServer server, ServerPlayer player, JsonObject query,
                               java.util.function.Consumer<JsonObject> reply) {
        JsonObject result = new JsonObject(); result.addProperty("ok", false);
        try {
            if (!enabled() || !server.isSameThread() || server.getPlayerList().getPlayer(player.getUUID()) != player
                || !BridgeSessions.authenticated(player) || !BridgeNetwork.isDriven(player))
                throw new IllegalStateException("当前角色尚未连接资源世界");
            JsonObject view = WorldCompatibility.playerView(player);
            if (view.get("waiting_ack").getAsBoolean() || !view.get("world_session").equals(query.get("world_session"))
                || !view.get("dim").equals(query.get("dim")) || !view.get("view").equals(query.get("view")))
                throw new IllegalStateException("当前世界仍在准备，请稍后再进入");
            if (!player.isAlive() || player.isPassenger()) throw new IllegalStateException("请由当前存活角色进入");
            boolean enter = query.get("t").getAsString().equals("survival_enter");
            Homes store = homes(server); Trip previous = store.trips.get(player.getUUID().toString());
            Position source = Position.capture(player), target;
            if (enter) {
                if (player.level().dimension() != Level.OVERWORLD || (previous != null && previous.active))
                    throw new IllegalStateException("请在帕鲁世界的工作台进入资源世界");
                if (!(player.containerMenu instanceof CraftingMenu) || !player.containerMenu.stillValid(player)
                    || player.containerMenu.containerId != query.get("container_id").getAsInt())
                    throw new IllegalStateException("请制作并打开身边的普通工作台");
                migrateLegacyRules(server, store);
                target = previous == null ? naturalStart(player) : previous.resume;
            } else {
                if (previous == null || !previous.active || !resourceDimension(player.level().dimension()))
                    throw new IllegalStateException("当前角色没有正在进行的资源旅程");
                target = previous.home;
            }
            ServerLevel destination = target.level(server);
            if (destination == null || !destination.isInWorldBounds(BlockPos.containing(target.at()))
                || !destination.getWorldBorder().isWithinBounds(BlockPos.containing(target.at())))
                throw new IllegalStateException("原旅程位置暂时不可用");
            // Vanilla returns carried/crafting items before moving the same avatar. It never creates a second bag.
            player.closeContainer();
            if (!player.teleportTo(destination, target.x, target.y, target.z, Set.of(), target.yaw, target.pitch, false))
                throw new IllegalStateException("原版传送尚未完成");
            store.put(player, enter ? new Trip(source, target, true) : new Trip(previous.home, source, false));
            result.addProperty("ok", true); result.addProperty("active", enter);
            result.addProperty("world_view_pending", true);
        } catch (RuntimeException error) { result.addProperty("error", error.getMessage()); }
        reply.accept(result);
    }

    private static boolean resourceDimension(ResourceKey<Level> key) {
        return key == LEVEL || key == Level.NETHER || key == Level.END;
    }
    /** One player-requested upgrade of the original air-only static bootstrap, never an every-boot rule override. */
    private static void migrateLegacyRules(MinecraftServer server, Homes store) {
        if (store.rulesMigrated) return;
        var generator = server.getWorldGenSettings().dimensions().overworld();
        var rules = server.getGameRules();
        boolean legacy = generator instanceof FlatLevelSource flat
            && flat.settings().getLayersInfo().stream().allMatch(layer -> layer.getBlockState().isAir())
            && !rules.get(GameRules.SPAWN_MOBS) && !rules.get(GameRules.SPAWN_MONSTERS)
            && !rules.get(GameRules.ADVANCE_TIME) && !rules.get(GameRules.ADVANCE_WEATHER);
        if (legacy) {
            for (var rule : List.of(GameRules.SPAWN_MOBS, GameRules.SPAWN_MONSTERS, GameRules.ADVANCE_TIME,
                GameRules.ADVANCE_WEATHER, GameRules.SPAWN_PATROLS, GameRules.SPAWN_PHANTOMS, GameRules.SPAWN_WANDERING_TRADERS))
                rules.set(rule, true, server);
        }
        store.rulesMigrated = true; store.setDirty();
    }
    private static Position naturalStart(ServerPlayer p) {
        ServerLevel level = p.level().getServer().getLevel(LEVEL);
        if (level == null) throw new IllegalStateException("正常资源维度尚未加载");
        var chunks = level.getChunkSource();
        var origin = chunks.getGenerator().getOrigin(chunks.randomState());
        BlockPos candidate = PlayerSpawnFinder.getSpawnPosInChunk(level, origin);
        if (candidate == null) candidate = origin.getMiddleBlockPosition(chunks.getGenerator().getSpawnHeight(level));
        BlockPos feet = p.adjustSpawnLocation(level, candidate);
        Vec3 at = Vec3.atBottomCenterOf(feet);
        var support = level.getBlockState(feet.below());
        var box = p.getBoundingBox().move(at.subtract(p.position()));
        if (!level.isInWorldBounds(feet) || !level.getWorldBorder().isWithinBounds(feet)
            || support.isAir() || support.is(Blocks.BARRIER) || !support.getFluidState().isEmpty()
            || support.getCollisionShape(level, feet.below()).isEmpty() || !level.noCollision(p, box)
            || level.containsAnyLiquid(box)) throw new IllegalStateException("天然出生地尚不安全，请稍后再试");
        return new Position(LEVEL.identifier().toString(), at.x, at.y, at.z, 0, 0);
    }

    public static ResourceKey<Level> netherReturn(ServerPlayer p) { return active(p) ? LEVEL : Level.OVERWORLD; }
    /** Called only at vanilla's two missing/default spawn return branches; valid beds and credits are untouched. */
    public static TeleportTransition fallbackSpawn(ServerPlayer p, TeleportTransition original) {
        if (!active(p) || original.newLevel().dimension() != Level.OVERWORLD) return original;
        Position start = naturalStart(p);
        return new TeleportTransition(start.level(p.level().getServer()), start.at(), original.deltaMovement(),
            original.yRot(), original.xRot(), original.missingRespawnBlock(), original.asPassenger(),
            original.relatives(), original.postTeleportTransition());
    }
    private SurvivalRealm() {}
}
