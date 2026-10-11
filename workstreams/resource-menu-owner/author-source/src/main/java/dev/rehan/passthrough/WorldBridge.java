package dev.rehan.passthrough;

import com.google.gson.JsonArray;
import com.google.gson.JsonElement;
import com.google.gson.JsonParser;
import com.mojang.serialization.JsonOps;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.ArrayDeque;
import java.util.NavigableMap;
import java.util.NavigableSet;
import java.util.TreeMap;
import java.util.TreeSet;
import java.util.UUID;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import com.google.gson.JsonObject;
import net.minecraft.core.registries.BuiltInRegistries;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import net.minecraft.core.BlockPos;
import net.minecraft.server.MinecraftServer;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.world.entity.Entity;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.Blocks;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.level.block.Portal;
import net.minecraft.world.phys.Vec3;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.levelgen.FlatLevelSource;
import net.minecraft.world.level.levelgen.flat.FlatLevelGeneratorSettings;
import net.minecraft.world.level.storage.LevelResource;
import net.minecraft.resources.RegistryOps;

/** Server-side half: the host's collision as invisible barrier blocks, commands, and events back to the host. */
public final class WorldBridge {
	private static volatile MinecraftServer server;
	/** While placing or removing the host's own ground: those changes aren't news to the host (server thread only). */
	private static boolean placingGround;
	private static GroundManager ground;

	private WorldBridge() {
	}

	static void attach(final MinecraftServer s) {
		server = s;
        BridgeNetwork.attach(s);
		WorldCompatibility.attach(s);
		ground = new GroundManager(s);
	}

	static void detach() {
		if (ground != null) ground.stop();
		ground = null;
		WorldCompatibility.detach();
		server = null;
		placingGround = false;
	}

	public static boolean ready() {
		return server != null;
	}

	static MinecraftServer server() {
		return server;
	}
	private static long columnKey(int x, int z) {
		return ((long)x << 32) ^ (z & 0xffffffffL);
	}

	/** Measured host columns: {x, z, yBottom, yTop, ...}, inclusive. Update owned support; only air gains barriers. */
	public static void solid(final int[] columns) {
		MinecraftServer s = server;
		if (s != null) solid(s.overworld(), columns);
	}

	/** A batch remains in its actual server world; the existing authenticated entry point owns its view scope. */
	public static void solid(final ServerLevel level, final int[] columns) {
		MinecraftServer s=server;
		if(s==null||level.getServer()!=s||columns.length>8192||columns.length%4!=0)return;
		int[] measured=columns.clone();
		s.execute(()->{if(server==s&&ground!=null)ground.measure(level,measured);});
	}

	/** Bounded removal of registered generated support. Unloaded claims remain in this world's journal. */
	public static void clearSolid() {
		MinecraftServer s=server;if(s==null)return;
		s.execute(()->{if(server==s&&ground!=null)ground.clear();});
	}

    public static void inspectAt(int x,int y,int z,java.util.function.Consumer<JsonObject> reply){
        MinecraftServer s=server;if(s==null){reply.accept(new JsonObject());return;}
        inspectAt(s.overworld(),x,y,z,reply);
    }
    public static void inspectAt(ServerLevel level,int x,int y,int z,java.util.function.Consumer<JsonObject> reply){
        MinecraftServer s=server;if(s==null||level.getServer()!=s){reply.accept(new JsonObject());return;}
        s.execute(()->{var pos=new BlockPos(x,y,z);var r=WorldCompatibility.inspectBlock(level,pos);r.addProperty("t","blockinspection");
            if(!r.get("loaded").getAsBoolean()){reply.accept(r);return;}
            r.addProperty("x",x);r.addProperty("y",y);r.addProperty("z",z);r.addProperty("state",level.getBlockState(pos).toString());
            r.addProperty("above",level.getBlockState(pos.above()).toString());r.addProperty("below",level.getBlockState(pos.below()).toString());
            var entity=level.getBlockEntity(pos);if(entity!=null)r.addProperty("entity",entity.getClass().getSimpleName());
            if(entity instanceof net.minecraft.world.Container c){var items=new JsonArray();for(int i=0;i<c.getContainerSize();i++){var a=c.getItem(i);if(a.isEmpty())continue;var o=new JsonObject();o.addProperty("slot",i);o.addProperty("item",BuiltInRegistries.ITEM.getKey(a.getItem()).toString());o.addProperty("count",a.getCount());items.add(o);}r.add("items",items);}
            reply.accept(r);
        });
    }
	/** Read-only authoritative state, returned on the integrated server thread. */
	public static void inspect(java.util.function.Consumer<com.google.gson.JsonObject> reply) {
		MinecraftServer s=server;
		if(s==null){reply.accept(new com.google.gson.JsonObject());return;}
		s.execute(() -> {
			var result=new com.google.gson.JsonObject();
			var players=new com.google.gson.JsonArray();
			for(var p:s.getPlayerList().getPlayers()){
				var o=new com.google.gson.JsonObject();
				o.addProperty("name",p.getName().getString());o.addProperty("uuid",p.getUUID().toString());
				o.addProperty("dim",WorldCompatibility.dimension(p.level()));
				o.addProperty("x",p.getX());o.addProperty("y",p.getY());o.addProperty("z",p.getZ());
				o.addProperty("health",p.getHealth());o.addProperty("grounded",p.onGround());
				var inventory=new com.google.gson.JsonArray();
				for(int i=0;i<p.getInventory().getContainerSize();i++){
					var stack=p.getInventory().getItem(i);if(stack.isEmpty())continue;
					var slot=new com.google.gson.JsonObject();slot.addProperty("slot",i);
					slot.addProperty("item",net.minecraft.core.registries.BuiltInRegistries.ITEM.getKey(stack.getItem()).toString());slot.addProperty("count",stack.getCount());inventory.add(slot);
				}
				o.add("inventory",inventory);players.add(o);
			}
			result.add("players",players);
			var items=new com.google.gson.JsonArray();
			for(var level:s.getAllLevels())for(var e:level.getAllEntities())if(e instanceof net.minecraft.world.entity.item.ItemEntity item){
				if(items.size()>=64)break;
				var o=new com.google.gson.JsonObject();o.addProperty("item",net.minecraft.core.registries.BuiltInRegistries.ITEM.getKey(item.getItem().getItem()).toString());o.addProperty("count",item.getItem().getCount());
				o.addProperty("x",item.getX());o.addProperty("y",item.getY());o.addProperty("z",item.getZ());o.addProperty("dim",WorldCompatibility.dimension(level));o.addProperty("uuid",item.getUUID().toString());items.add(o);
			}
			result.add("dropped_items",items);result.add("world_compat",WorldCompatibility.status());
			if(ground!=null)result.add("generated_ground",ground.status());reply.accept(result);
		});
	}

	/** Run a command as the server (op). Results go to the log, not to chat (send_command_feedback is off). */
	public static void command(final String command) {
		MinecraftServer s = server;
		if (s == null) {
			return;
		}

		s.execute(() -> {
			Passthrough.LOG.info("command: {}", command);
			s.getCommands().performPrefixedCommand(s.createCommandSourceStack(), command);
		});
	}

	/** Projectiles share PalEntityBridge's UUID/epoch/dimension snapshots and vanilla server collision. */
	static void tick(final MinecraftServer s) {
		WorldCompatibility.tick(s);
		if(ground!=null&&server==s)ground.tick();
		if (Passthrough.active) {
            reportDrops(s);
		}

		MobWar.tick(s);
		Nether.tick(s);
	}

    private static int dropTicks;
    private static void reportDrops(MinecraftServer server){
        if(++dropTicks%4!=0)return;
        for(ServerPlayer player:server.getPlayerList().getPlayers()){
            JsonObject view=WorldCompatibility.playerView(player);
            if(view.get("waiting_ack").getAsBoolean())continue;
            ServerLevel level=player.level();JsonObject r=new JsonObject();
            r.addProperty("t","drops");r.addProperty("unix",System.currentTimeMillis()/1000);
            r.addProperty("player",player.getUUID().toString());
            r.addProperty("world_session",view.get("world_session").getAsString());
            r.addProperty("dim",view.get("dim").getAsString());r.addProperty("view",view.get("view").getAsLong());
            JsonArray items=new JsonArray();
            for(Entity e:level.getEntities((Entity)null,player.getBoundingBox().inflate(96),a->a instanceof net.minecraft.world.entity.item.ItemEntity)){
                var item=(net.minecraft.world.entity.item.ItemEntity)e;JsonObject row=new JsonObject();
                row.addProperty("id",item.getId());row.addProperty("uuid",item.getUUID().toString());
                row.addProperty("item",BuiltInRegistries.ITEM.getKey(item.getItem().getItem()).toString());row.addProperty("count",item.getItem().getCount());
                row.addProperty("x",e.getX());row.addProperty("y",e.getY());row.addProperty("z",e.getZ());items.add(row);
            }
            r.add("items",items);
            if(server.isDedicatedServer()){BridgeNetwork.eventFor(player,r.toString());continue;}
            try{var dir=java.nio.file.Path.of(System.getProperty("palcraft.bridgeDir","D:/PalworldServer-LAN/PalCraft-Dev/bridge"));var temp=dir.resolve("drops.tmp");java.nio.file.Files.writeString(temp,r.toString());java.nio.file.Files.move(temp,dir.resolve("drops.json"),java.nio.file.StandardCopyOption.REPLACE_EXISTING,java.nio.file.StandardCopyOption.ATOMIC_MOVE);}catch(java.io.IOException e){Passthrough.LOG.debug("drop display awaiting host: {}",e.toString());}
        }
    }

	/** Runtime handles and client traces cannot move, discard or damage a real projectile. */
	@Deprecated
	public static void projectileHit(final int id, final double x, final double y, final double z, final boolean stick) {
		Passthrough.LOG.warn("Rejected legacy projhit for runtime entity {}; vanilla server collision owns impact", id);
	}

	/** Server thread, from Level.setBlock: remember the change; flushed once per tick. */
	public static void onBlockChanged(final ServerLevel level, final BlockPos pos, final BlockState state) {
		onBlockChanged(level, pos, state, 0);
	}
	public static void onBlockChanged(final ServerLevel level, final BlockPos pos, final BlockState state, final int flags) {
		if (!placingGround) {
			if(ground!=null)ground.forget(level,pos,state);
		}
		if (!Passthrough.active) return;
		if (level == level.getServer().overworld()) Nether.onBlockChanged(pos, state);
		if (!placingGround) WorldCompatibility.blockChanged(level, pos, flags);
	}

	public static void onBlockEntityChanged(final ServerLevel level, final BlockPos pos, final String cause) {
		if (!placingGround) WorldCompatibility.blockEntityChanged(level, pos, cause);
	}

	public static void onPortalEnter(final ServerLevel level, final Entity entity, final Portal portal, final BlockPos pos) {
		WorldCompatibility.portalEnter(level, entity, portal, pos);
	}

	/** While on, block changes are the host's own ground being edited (not reported as blocks to collide with). */
	static void quietGround(final boolean on) {
		placingGround = on;
	}

	/** Flush the bounded authoritative delta queue. Legacy solid fields coexist with full v2 state. */
	static void flush(final MinecraftServer s) {
		WorldCompatibility.flush();
	}

	/** Loaded chunks in the player's own dimension, streamed in bounded replace snapshots. */
    public static void sync(final int radius){ sync(radius,null); }
    public static void sync(final int radius,final String requestId){
        MinecraftServer s=server;if(s==null||s.getPlayerList().getPlayers().isEmpty())return;syncFor(s.getPlayerList().getPlayers().get(0),radius,requestId);
    }
    public static void syncFor(final ServerPlayer player,final int radius){ syncFor(player,radius,null); }
    public static void syncFor(final ServerPlayer player,final int radius,final String requestId){
        MinecraftServer s=server;if(s==null)return;
        s.execute(()->WorldCompatibility.syncFor(player,radius,requestId));
	}

	/** Start vanilla gliding using the player's own equipped gear; stopping never deletes or gives equipment. */
	public static void glide(final boolean start, final double speed) {
		MinecraftServer s = server;
		if (s == null) {
			return;
		}

		s.execute(() -> {
			if (s.getPlayerList().getPlayers().isEmpty()) {
				return;
			}

			ServerPlayer player = s.getPlayerList().getPlayers().get(0);
			if (start) {
				player.tryToStartFallFlying();
			} else {
				player.stopFallFlying();
			}
		});
	}

	/** `source`: what exploded or was blown up, e.g. "tnt", "creeper", "fireball" (a ghast's). */
	public static void onExplosion(final Vec3 center, final float radius, final String source) {
		MinecraftServer s=server;if(s!=null)onExplosion(s.overworld(),center,radius,source,-1,"unknown");
	}
	public static void onExplosion(final ServerLevel level, final Vec3 center, final float radius, final String source,
			final int affectedCount, final String interaction) {
		WorldCompatibility.explosion(level,center,radius,source,affectedCount,interaction);
	}
    /** World-bound, local-column ground journal. Only the existing server tick touches Minecraft blocks. */
    private static final class GroundManager {
        private static final int QUEUE_CAP=8192,CACHE_CAP=64,READ_BYTES=16384,READ_LINES=4,SCAN_BUDGET=128,OP_BUDGET=32,
            SELECT_BUDGET=16,CACHE_PROBE_BUDGET=4,PLAYER_REFRESH_BUDGET=8,LOCAL_PLAYER_BUDGET=16;
        private static final String GENERATED="generated_from_air",MIGRATED="legacy_unregistered_managed_migration",
            RECOVERED="unconfirmed_generation_intent_managed_migration";
        private final MinecraftServer owner;
        private final ServerLevel level;
        private final long seed;
        private final String generator,savePath;
        private final Path root;
        private final boolean eligible;
        private final ExecutorService io=Executors.newSingleThreadExecutor(r->{Thread t=new Thread(r,"palcraft-ground-journal");t.setDaemon(true);return t;});
        private final LinkedHashMap<Long,GroundChunk> chunks=new LinkedHashMap<>(16,.75f,true);
        private Map<Long,GroundJob> jobs=new HashMap<>();
        private final GroundQueue[] fresh={new GroundQueue(),new GroundQueue(),new GroundQueue()};
        private final GroundQueue background=new GroundQueue();
        private final Map<UUID,PlayerCell> playerCells=new HashMap<>();
        private final Map<Long,PlayerBucket> playerBuckets=new HashMap<>();
        private final ArrayDeque<GroundChunk> cacheClock=new ArrayDeque<>();
        private final ArrayDeque<GroundChunk> metadataChunks=new ArrayDeque<>();
        private PlayerCell playerClockHead,playerClockTail;
        private int playerCursor;
        private long clearEpoch;
        private int maintenanceVisits,selectorVisits,playerVisits,cacheVisits;
        private CompletableFuture<ReadSlice> reading;
        private GroundChunk readChunk;
        private CompletableFuture<Void> writing;
        private GroundPlan plan;
        private boolean committing,stopped;
        private String error;
        private long placedCount,removedOwned,migratedRemoved,migratedAdopted,skipped,queueRejected;
        GroundManager(MinecraftServer owner) {
            this.owner=owner;level=owner.overworld();seed=level.getSeed();
            Path actualRoot=owner.getWorldPath(LevelResource.ROOT).toAbsolutePath().normalize();
            savePath=actualRoot.toString();root=actualRoot.resolve("data/palcraft-generated-ground-v1/overworld");
            String settings="";boolean managed=false;
            var source=level.getChunkSource().getGenerator();
            if(level.dimension()==Level.OVERWORLD&&source instanceof FlatLevelSource flat
                &&!flat.settings().getLayersInfo().isEmpty()
                &&flat.settings().getLayersInfo().stream().allMatch(layer->layer.getBlockState().isAir())) {
                try {
                    JsonObject encoded=FlatLevelGeneratorSettings.CODEC.encodeStart(RegistryOps.create(JsonOps.INSTANCE,level.registryAccess()),flat.settings()).getOrThrow().getAsJsonObject();
                    managed=(!encoded.has("features")||!encoded.get("features").getAsBoolean())
                        &&(!encoded.has("lakes")||!encoded.get("lakes").getAsBoolean());
                    settings=encoded.toString();
                }catch(RuntimeException unavailable){error="overlay_generator_metadata_unavailable:"+unavailable;}
            }
            generator=settings;eligible=managed;
        }
        private void refreshPlayers() {
            List<ServerPlayer> players=owner.getPlayerList().getPlayers();
            if(players.isEmpty())playerCursor=0;
            for(int i=0;i<Math.min(PLAYER_REFRESH_BUDGET,players.size());i++) {
                if(playerCursor>=players.size())playerCursor=0;
                ServerPlayer player=players.get(playerCursor++);playerVisits++;
                PlayerCell old=playerCells.get(player.getUUID());
                if(player.level()!=level){if(old!=null){playerCells.remove(player.getUUID(),old);old.unlink();}continue;}
                long key=columnKey(((int)Math.floor(player.getX()))>>5,((int)Math.floor(player.getZ()))>>5);
                if(old!=null&&old.player==player&&old.key==key)continue;
                if(old!=null&&old.player!=player)old.unlink();
                PlayerBucket bucket=playerBuckets.computeIfAbsent(key,ignored->new PlayerBucket());
                if(old!=null&&old.player==player){old.move(key,bucket);continue;}
                PlayerCell cell=new PlayerCell(player,key,bucket);cell.next=bucket.head;if(cell.next!=null)cell.next.previous=cell;bucket.head=cell;
                playerCells.put(player.getUUID(),cell);cell.linkClock();
            }
            for(int i=0;i<PLAYER_REFRESH_BUDGET&&playerClockHead!=null;i++) {
                PlayerCell cell=playerClockHead;
                if(owner.getPlayerList().getPlayer(cell.player.getUUID())!=cell.player||cell.player.level()!=level) {
                    playerCells.remove(cell.player.getUUID(),cell);cell.unlink();
                } else {cell.unlinkClock();cell.linkClock();}
            }
        }
        private LocalProbe probe(int x,int z) {
            int checks=0;ServerPlayer closest=null;double best=Double.MAX_VALUE;
            int cx=x>>5,cz=z>>5;
            for(int dx=-1;dx<=1;dx++)for(int dz=-1;dz<=1;dz++) {
                PlayerBucket bucket=playerBuckets.get(columnKey(cx+dx,cz+dz));
                PlayerCell cell=bucket==null?null:bucket.head;
                while(cell!=null&&checks<LOCAL_PLAYER_BUDGET) {
                    PlayerCell next=cell.next;ServerPlayer p=cell.player;checks++;playerVisits++;
                    if(owner.getPlayerList().getPlayer(p.getUUID())!=p||p.level()!=level) {
                        playerCells.remove(p.getUUID(),cell);cell.unlink();
                    } else if(Math.abs(p.getX()-x)<=32&&Math.abs(p.getZ()-z)<=32) {
                        double px=p.getX()-x,pz=p.getZ()-z,distance=px*px+pz*pz;
                        if(distance<best){best=distance;closest=p;}
                    }
                    cell=next;
                }
                if(checks>=LOCAL_PLAYER_BUDGET)return closest==null?null:new LocalProbe(closest,best);
            }
            return closest==null?null:new LocalProbe(closest,best);
        }
        private boolean local(int x,int z){return probe(x,z)!=null;}
        private boolean loaded(int x,int z){return level.getChunkSource().getChunkNow(x>>4,z>>4)!=null;}
        private void enqueue(GroundJob job){(job.phase==0?fresh[job.nearBand]:background).add(job);}
        private GroundJob pollJob(){for(GroundQueue queue:fresh){GroundJob job=queue.poll();if(job!=null)return job;}return background.poll();}
        private void clearQueues(){for(GroundQueue queue:fresh)queue.clear();background.clear();}
        private void removeJob(GroundJob job){if(jobs.remove(columnKey(job.x,job.z),job)&&job.queue!=null)job.queue.remove(job);}
        void measure(ServerLevel actual,int[] columns) {
            if(stopped||!eligible||actual!=level||actual.getServer()!=owner)return;
            refreshPlayers();
            for(int i=0;i<columns.length;i+=4) {
                int x=columns[i],z=columns[i+1],bottom=Math.max(level.getMinY(),columns[i+2]),top=Math.min(level.getMaxY(),columns[i+3]);
                if(Math.abs((long)x)>29999900||Math.abs((long)z)>29999900||bottom>top||!loaded(x,z))continue;
                LocalProbe near=probe(x,z);if(near==null)continue;int band=near.distance<=16?0:near.distance<=256?1:2;
                long key=columnKey(x,z);GroundJob job=jobs.get(key);
                if(job==null){if(jobs.size()>=QUEUE_CAP){queueRejected++;continue;}job=new GroundJob(x,z,bottom,top);job.nearBand=band;jobs.put(key,job);enqueue(job);}
                else if(job.bottom!=bottom||job.top!=top){job.reset(bottom,top);job.nearBand=band;enqueue(job);}
                else if(job.phase==0&&job.nearBand!=band){job.nearBand=band;enqueue(job);}
            }
        }
        private void metadata(GroundChunk chunk){if(!chunk.metadataQueued){chunk.metadataQueued=true;metadataChunks.addLast(chunk);}}
        void forget(ServerLevel actual,BlockPos pos,BlockState state) {
            if(stopped||actual!=level)return;
            GroundChunk chunk=chunks.get(columnKey(pos.getX()>>4,pos.getZ()>>4));
            if(chunk!=null&&chunk.ready) {
                boolean relinquished=chunk.removeOwned(pos)!=null;relinquished=chunk.removeUnconfirmed(pos)||relinquished;
                if(relinquished){chunk.releases.put(pos.immutable(),new GroundOp("release",pos.immutable(),state.toString(),"ordinary_block_change",null));metadata(chunk);}
            }
        }
        void clear(){jobs=new HashMap<>();clearQueues();clearEpoch++;}
        private GroundChunk chunk(int x,int z) {
            long key=columnKey(x>>4,z>>4);GroundChunk found=chunks.get(key);if(found!=null)return found;
            if(chunks.size()>=CACHE_CAP) {
                boolean freed=false;
                for(int i=0;i<CACHE_PROBE_BUDGET&&!cacheClock.isEmpty();i++) {
                    GroundChunk old=cacheClock.removeFirst();cacheVisits++;
                    if(chunks.get(columnKey(old.x,old.z))!=old)continue;
                    if(old!=readChunk&&(plan==null||old!=plan.chunk)&&old.releases.isEmpty()
                        &&old.clearSeen==clearEpoch&&!old.clearQueued&&!old.metadataQueued) {
                        chunks.remove(columnKey(old.x,old.z));freed=true;break;
                    }
                    cacheClock.addLast(old);
                }
                if(!freed)return null;
            }
            GroundChunk created=new GroundChunk(x>>4,z>>4);created.clearSeen=clearEpoch;chunks.put(key,created);cacheClock.addLast(created);return created;
        }
        private void startRead(GroundChunk chunk) {
            readChunk=chunk;reading=CompletableFuture.supplyAsync(()->{
                try {
                    List<String> lines=chunk.reader.poll(READ_LINES,READ_BYTES);
                    boolean end=!Files.exists(chunk.path)||chunk.reader.offset()>=Files.size(chunk.path);
                    return new ReadSlice(lines,end,chunk.reader.partialBytes()>0||chunk.reader.oversizedLines()>0);
                }catch(IOException failure){throw new java.util.concurrent.CompletionException(failure);}
            },io);
        }
        private void scope(JsonObject row,GroundChunk chunk) {
            row.addProperty("schema",1);row.addProperty("dimension","minecraft:overworld");row.addProperty("world_seed",seed);
            row.addProperty("generator",generator);row.addProperty("actual_mc_save_path",savePath);
            row.addProperty("chunk_x",chunk.x);row.addProperty("chunk_z",chunk.z);row.addProperty("game_time",level.getGameTime());
        }
        private JsonObject record(GroundPlan current,boolean commit) {
            JsonObject row=new JsonObject();scope(row,current.chunk);row.addProperty("kind",commit?"commit":"prepare");
            row.addProperty("sequence",current.sequence);JsonArray ops=new JsonArray();
            for(GroundOp op:current.ops) {
                JsonObject r=new JsonObject();r.addProperty("op",op.kind);r.addProperty("x",op.pos.getX());r.addProperty("y",op.pos.getY());r.addProperty("z",op.pos.getZ());
                r.addProperty("before",op.before);r.addProperty("after",op.after);r.addProperty("origin",op.origin);
                if(op.job!=null){r.addProperty("measured_bottom",op.bottom);r.addProperty("measured_top",op.top);}
                if(commit){r.addProperty("applied",op.applied);r.addProperty("block_mutated",op.blockMutated);}
                ops.add(r);
            }
            row.add("operations",ops);return row;
        }
        private CompletableFuture<Void> append(GroundChunk chunk,JsonObject row) {
            byte[] bytes=(row.toString()+"\n").getBytes(StandardCharsets.UTF_8);
            if(bytes.length>131072)throw new IllegalStateException("Ground journal record byte limit");
            return appendBytes(chunk,bytes);
        }
        private CompletableFuture<Void> appendBytes(GroundChunk chunk,byte[] bytes) {
            return CompletableFuture.runAsync(()->{
                try {
                    Files.createDirectories(root);
                    try(FileChannel file=FileChannel.open(chunk.path,StandardOpenOption.CREATE,StandardOpenOption.WRITE,StandardOpenOption.APPEND)) {
                        try(var lock=file.lock()) {
                            ByteBuffer data=ByteBuffer.wrap(bytes);while(data.hasRemaining())file.write(data);file.force(true);
                        }
                    }
                }catch(IOException failure){throw new java.util.concurrent.CompletionException(failure);}
            },io);
        }
        private void replay(GroundChunk chunk,String raw) {
            JsonObject row=JsonParser.parseString(raw).getAsJsonObject();
            if(row.get("schema").getAsInt()!=1||!row.get("dimension").getAsString().equals("minecraft:overworld")
                ||row.get("world_seed").getAsLong()!=seed||!row.get("generator").getAsString().equals(generator)
                ||row.get("chunk_x").getAsInt()!=chunk.x||row.get("chunk_z").getAsInt()!=chunk.z)
                throw new IllegalStateException("Ground journal actual-world scope mismatch");
            chunk.sequence=Math.max(chunk.sequence,row.get("sequence").getAsLong());
            String kind=row.get("kind").getAsString();
            if(row.getAsJsonArray("operations").size()>OP_BUDGET)throw new IllegalStateException("Ground journal operation budget");
            if(kind.equals("prepare")){
                if(chunk.prepared.size()>=256)throw new IllegalStateException("Unconfirmed ground intent limit; preserved");
                chunk.prepared.put(row.get("sequence").getAsLong(),row.getAsJsonArray("operations").deepCopy());return;
            }
            if(!kind.equals("commit"))throw new IllegalStateException("Ground journal kind");
            JsonArray prior=chunk.prepared.remove(row.get("sequence").getAsLong());
            JsonArray committed=row.getAsJsonArray("operations");
            if(prior==null||prior.size()!=committed.size())throw new IllegalStateException("Ground commit without matching prepared intent");
            for(int i=0;i<committed.size();i++) {
                JsonObject q=prior.get(i).getAsJsonObject(),r=committed.get(i).getAsJsonObject();
                for(String key:List.of("op","x","y","z","before","after","origin","measured_bottom","measured_top"))
                    if(!java.util.Objects.equals(q.get(key),r.get(key)))throw new IllegalStateException("Ground commit intent changed");
            }
            for(JsonElement element:committed) {
                JsonObject op=element.getAsJsonObject();if(!op.get("applied").getAsBoolean())continue;
                BlockPos pos=new BlockPos(op.get("x").getAsInt(),op.get("y").getAsInt(),op.get("z").getAsInt());
                if((pos.getX()>>4)!=chunk.x||(pos.getZ()>>4)!=chunk.z||!level.isInWorldBounds(pos))throw new IllegalStateException("Ground journal position scope");
                switch(op.get("op").getAsString()) {
                    case "place" -> {chunk.putOwned(pos,GENERATED);chunk.resolved.put(pos,row.get("sequence").getAsLong());}
                    case "adopt_legacy" -> chunk.putOwned(pos,MIGRATED);
                    case "adopt_prepared" -> {chunk.putOwned(pos,RECOVERED);chunk.resolved.put(pos,row.get("sequence").getAsLong());}
                    case "remove_owned","remove_legacy","remove_prepared","release" -> {chunk.removeOwned(pos);chunk.resolved.put(pos,row.get("sequence").getAsLong());}
                    case "migration_done" -> chunk.migrated.add(columnKey(pos.getX(),pos.getZ()));
                    case "clear_request" -> chunk.clearRequested=true;
                    case "clear_complete" -> chunk.clearRequested=false;
                    default -> throw new IllegalStateException("Ground journal operation");
                }
            }
        }
        private void apply(GroundPlan current) {
            boolean old=placingGround;placingGround=true;Set<GroundJob> retry=new HashSet<>();
            try {for(GroundOp op:current.ops) {
                if(stopped||server!=owner){skipped++;continue;}
                if(op.kind.equals("release")){current.chunk.removeOwned(op.pos);current.chunk.removeUnconfirmed(op.pos);op.applied=true;continue;}
                if(op.kind.equals("clear_request")){current.chunk.clearRequested=true;current.chunk.clearColumn=null;current.chunk.clearY=Integer.MIN_VALUE;current.chunk.clearPassDone=false;op.applied=true;continue;}
                if(op.kind.equals("clear_complete")){if(current.chunk.owned.isEmpty()){current.chunk.clearRequested=false;op.applied=true;}continue;}
                if(!loaded(op.pos.getX(),op.pos.getZ())){skipped++;if(op.job!=null)retry.add(op.job);continue;}
                if(op.job!=null&&(jobs.get(columnKey(op.job.x,op.job.z))!=op.job||op.job.version!=op.version)){skipped++;continue;}
                if(op.job!=null&&!local(op.job.x,op.job.z)){skipped++;retry.add(op.job);continue;}
                BlockState actual=level.getBlockState(op.pos);long column=columnKey(op.pos.getX(),op.pos.getZ());
                if(op.kind.equals("migration_done")){
                    if(!retry.contains(op.job)){current.chunk.migrated.add(column);op.applied=true;}continue;
                }
                if(!actual.toString().equals(op.before)){skipped++;if(op.job!=null)retry.add(op.job);continue;}
                switch(op.kind) {
                    case "place" -> {if(actual.isAir()&&level.setBlock(op.pos,Blocks.BARRIER.defaultBlockState(),Block.UPDATE_CLIENTS|Block.UPDATE_KNOWN_SHAPE)) {
                        current.chunk.putOwned(op.pos,GENERATED);current.chunk.removeUnconfirmed(op.pos);op.applied=true;op.blockMutated=true;placedCount++;
                    }}
                    case "adopt_legacy" -> {if(!current.chunk.migrated.contains(column)&&!current.chunk.owned.containsKey(op.pos)&&actual.equals(Blocks.BARRIER.defaultBlockState())) {
                        current.chunk.putOwned(op.pos,MIGRATED);op.applied=true;migratedAdopted++;
                    }}
                    case "adopt_prepared" -> {if(current.chunk.unconfirmed.contains(op.pos)&&!current.chunk.owned.containsKey(op.pos)&&actual.equals(Blocks.BARRIER.defaultBlockState())) {
                        current.chunk.putOwned(op.pos,RECOVERED);current.chunk.removeUnconfirmed(op.pos);op.applied=true;migratedAdopted++;
                    }}
                    case "remove_owned" -> {if(op.origin.equals(current.chunk.owned.get(op.pos))&&actual.equals(Blocks.BARRIER.defaultBlockState())
                        &&level.setBlock(op.pos,Blocks.AIR.defaultBlockState(),Block.UPDATE_CLIENTS|Block.UPDATE_KNOWN_SHAPE)) {
                        current.chunk.removeOwned(op.pos);op.applied=true;op.blockMutated=true;removedOwned++;
                    }}
                    case "remove_legacy" -> {if(!current.chunk.migrated.contains(column)&&!current.chunk.owned.containsKey(op.pos)&&actual.equals(Blocks.BARRIER.defaultBlockState())
                        &&level.setBlock(op.pos,Blocks.AIR.defaultBlockState(),Block.UPDATE_CLIENTS|Block.UPDATE_KNOWN_SHAPE)) {
                        op.applied=true;op.blockMutated=true;migratedRemoved++;
                    }}
                    case "remove_prepared" -> {if(current.chunk.unconfirmed.contains(op.pos)&&!current.chunk.owned.containsKey(op.pos)&&actual.equals(Blocks.BARRIER.defaultBlockState())
                        &&level.setBlock(op.pos,Blocks.AIR.defaultBlockState(),Block.UPDATE_CLIENTS|Block.UPDATE_KNOWN_SHAPE)) {
                        current.chunk.removeUnconfirmed(op.pos);op.applied=true;op.blockMutated=true;migratedRemoved++;
                    }}
                    default -> throw new IllegalStateException("Ground mutation kind");
                }
                if(!op.applied&&op.job!=null)retry.add(op.job);
            }}finally {
                placingGround=old;
                for(GroundJob job:retry)if(jobs.get(columnKey(job.x,job.z))==job){job.reset(job.bottom,job.top);enqueue(job);}
            }
        }
        private GroundOp examine(GroundChunk chunk,GroundJob job,int y,boolean support) {
            BlockPos pos=new BlockPos(job.x,y,job.z);if(!level.isInWorldBounds(pos))return null;
            BlockState actual=level.getBlockState(pos);String claim=chunk.owned.get(pos);
            if(support&&actual.isAir())return new GroundOp("place",pos,actual.toString(),GENERATED,job);
            if(claim!=null&&!actual.equals(Blocks.BARRIER.defaultBlockState()))return new GroundOp("release",pos,actual.toString(),claim,job);
            if(support) {
                if(claim==null&&chunk.unconfirmed.contains(pos)&&actual.equals(Blocks.BARRIER.defaultBlockState()))
                    return new GroundOp("adopt_prepared",pos,actual.toString(),RECOVERED,job);
                if(claim==null&&!chunk.migrated.contains(columnKey(job.x,job.z))&&actual.equals(Blocks.BARRIER.defaultBlockState()))
                    return new GroundOp("adopt_legacy",pos,actual.toString(),MIGRATED,job);
            } else if(actual.equals(Blocks.BARRIER.defaultBlockState())) {
                if(claim!=null)return new GroundOp("remove_owned",pos,actual.toString(),claim,job);
                if(chunk.unconfirmed.contains(pos))return new GroundOp("remove_prepared",pos,actual.toString(),RECOVERED,job);
                if(!chunk.migrated.contains(columnKey(job.x,job.z)))return new GroundOp("remove_legacy",pos,actual.toString(),MIGRATED,job);
            }
            return null;
        }
        private void maintainCache() {
            for(int i=0;i<CACHE_PROBE_BUDGET&&!cacheClock.isEmpty();i++) {
                GroundChunk chunk=cacheClock.removeFirst();cacheVisits++;
                if(chunks.get(columnKey(chunk.x,chunk.z))!=chunk)continue;
                if(chunk.clearSeen!=clearEpoch){chunk.clearSeen=clearEpoch;chunk.clearQueued=true;metadata(chunk);}
                else if(chunk.clearRequested&&loaded(chunk.x<<4,chunk.z<<4))metadata(chunk);
                cacheClock.addLast(chunk);
            }
        }
        private boolean finishRead(GroundChunk chunk) {
            int visits=0;
            while(visits<SCAN_BUDGET) {
                if(chunk.finishEntry==null||chunk.finishIndex>=chunk.finishEntry.getValue().size()) {
                    if(!chunk.finishIterator.hasNext()){chunk.ready=true;chunk.finishing=false;chunk.finishIterator=null;return true;}
                    chunk.finishEntry=chunk.finishIterator.next();chunk.finishIndex=0;visits++;maintenanceVisits++;
                    if(visits>=SCAN_BUDGET)break;
                }
                JsonObject op=chunk.finishEntry.getValue().get(chunk.finishIndex++).getAsJsonObject();visits++;maintenanceVisits++;
                if(!op.get("op").getAsString().equals("place"))continue;
                BlockPos pos=new BlockPos(op.get("x").getAsInt(),op.get("y").getAsInt(),op.get("z").getAsInt());
                if((pos.getX()>>4)!=chunk.x||(pos.getZ()>>4)!=chunk.z||!level.isInWorldBounds(pos))throw new IllegalStateException("Unconfirmed ground position scope");
                if(chunk.finishEntry.getKey()>chunk.resolved.getOrDefault(pos,-1L))chunk.addUnconfirmed(pos);
            }
            return false;
        }
        private GroundOp step(GroundChunk chunk,GroundJob job,LocalProbe local) {
            long column=columnKey(job.x,job.z);
            if(!job.prioritySet){job.priorityRoof=Math.max(job.top+1,Math.min(level.getMaxY(),(int)Math.ceil(local.player.getBoundingBox().maxY)));job.prioritySet=true;}
            if(job.phase==0) {
                if(job.priorityStage==0){job.priorityStage=1;job.y=job.top+1;return examine(chunk,job,job.top,true);}
                if(job.y<=job.priorityRoof)return examine(chunk,job,job.y++,false);
                job.phase=1;job.y=job.top-1;return null;
            }
            if(job.phase==1) {
                if(job.y>=job.bottom)return examine(chunk,job,job.y--,true);
                job.phase=chunk.migrated.contains(column)?4:2;job.y=job.priorityRoof+1;return null;
            }
            if(job.phase==2) {
                if(job.y<=level.getMaxY())return examine(chunk,job,job.y++,false);
                job.phase=3;job.y=job.bottom-1;return null;
            }
            if(job.phase==3) {
                if(job.y>=level.getMinY())return examine(chunk,job,job.y--,false);
                job.phase=4;return null;
            }
            if(job.phase==4) {
                if(!chunk.migrated.contains(column)) {
                    job.phase=5;job.doneSubmitted=true;
                    return new GroundOp("migration_done",new BlockPos(job.x,job.bottom,job.z),"unchanged","controlled_measured_column_migration_complete",job);
                }
                Integer y=chunk.nextY(column,job.cleanupY);
                if(y==null){job.phase=5;return null;}
                job.cleanupY=y;
                return y<job.bottom||y>job.top?examine(chunk,job,y,false):null;
            }
            return null;
        }
        void tick() {
            if(stopped||!eligible||server!=owner||error!=null)return;
            maintenanceVisits=selectorVisits=playerVisits=cacheVisits=0;
            try {
                refreshPlayers();maintainCache();
                if(readChunk!=null&&readChunk.finishing){if(finishRead(readChunk))readChunk=null;return;}
                if(reading!=null) {
                    if(!reading.isDone())return;
                    ReadSlice slice=reading.join();for(String line:slice.lines)replay(readChunk,line);
                    reading=null;
                    if(slice.end) {
                        if(slice.torn)throw new IllegalStateException("Ground journal torn/oversized tail; preserved, no new mutation");
                        readChunk.finishing=true;readChunk.finishIterator=readChunk.prepared.entrySet().iterator();
                        if(finishRead(readChunk))readChunk=null;
                    } else readChunk=null;
                    return;
                }
                if(writing!=null) {
                    if(!writing.isDone())return;writing.join();writing=null;
                    if(!committing){apply(plan);committing=true;writing=append(plan.chunk,record(plan,true));}
                    else {
                        for(GroundOp op:plan.ops)if(op.job!=null&&op.job.version==op.version&&op.job.phase==5
                            &&plan.chunk.migrated.contains(columnKey(op.job.x,op.job.z)))removeJob(op.job);
                        if(!plan.chunk.releases.isEmpty()||plan.chunk.clearQueued||plan.chunk.clearRequested&&loaded(plan.chunk.x<<4,plan.chunk.z<<4))metadata(plan.chunk);
                        plan=null;committing=false;
                    }
                    return;
                }
                List<Selection> sampled=new ArrayList<>(SELECT_BUDGET);Selection best=null;
                for(int i=0;i<SELECT_BUDGET;i++) {
                    GroundJob job=pollJob();if(job==null)break;selectorVisits++;
                    if(jobs.get(columnKey(job.x,job.z))!=job)continue;
                    LocalProbe near=probe(job.x,job.z);
                    if(near==null){removeJob(job);continue;}
                    if(!loaded(job.x,job.z)){background.add(job);continue;}
                    job.nearBand=near.distance<=16?0:near.distance<=256?1:2;
                    Selection candidate=new Selection(job,near);sampled.add(candidate);
                    if(best==null||(job.phase==0&&best.job.phase!=0)||(job.phase==0)==(best.job.phase==0)&&near.distance<best.probe.distance)best=candidate;
                }
                GroundChunk chosen=null;
                for(int i=0;i<CACHE_PROBE_BUDGET&&!metadataChunks.isEmpty();i++) {
                    GroundChunk chunk=metadataChunks.removeFirst();selectorVisits++;chunk.metadataQueued=false;
                    if(chunks.get(columnKey(chunk.x,chunk.z))==chunk&&(!chunk.releases.isEmpty()||chunk.clearQueued||chunk.clearRequested&&loaded(chunk.x<<4,chunk.z<<4))){chosen=chunk;break;}
                }
                if(chosen==null&&best!=null)chosen=chunk(best.job.x,best.job.z);
                if(chosen==null){for(Selection candidate:sampled)enqueue(candidate.job);return;}
                if(!chosen.ready){metadata(chosen);for(Selection candidate:sampled)enqueue(candidate.job);startRead(chosen);return;}
                List<GroundOp> ops=new ArrayList<>(OP_BUDGET);int visits=0;
                for(var it=chosen.releases.entrySet().iterator();it.hasNext()&&ops.size()<OP_BUDGET;) {ops.add(it.next().getValue());it.remove();visits++;maintenanceVisits++;}
                if(chosen.clearQueued&&ops.size()<OP_BUDGET) {
                    ops.add(new GroundOp("clear_request",new BlockPos(chosen.x<<4,level.getMinY(),chosen.z<<4),"metadata","registered_ground_clear_request",null));chosen.clearQueued=false;
                } else if(chosen.clearRequested&&loaded(chosen.x<<4,chosen.z<<4)) {
                    while(visits<SCAN_BUDGET&&ops.size()<OP_BUDGET&&!chosen.clearPassDone) {
                        BlockPos pos=chosen.nextClear();visits++;maintenanceVisits++;
                        if(pos==null)continue;
                        BlockState actual=level.getBlockState(pos);
                        ops.add(new GroundOp(actual.equals(Blocks.BARRIER.defaultBlockState())?"remove_owned":"release",pos,actual.toString(),chosen.owned.get(pos),null));
                    }
                    if(chosen.owned.isEmpty()&&ops.size()<OP_BUDGET)ops.add(new GroundOp("clear_complete",new BlockPos(chosen.x<<4,level.getMinY(),chosen.z<<4),"metadata","registered_ground_clear_complete",null));
                    else if(chosen.clearPassDone){chosen.clearPassDone=false;chosen.clearColumn=null;chosen.clearY=Integer.MIN_VALUE;}
                } else for(Selection candidate:sampled) {
                    GroundJob job=candidate.job;
                    if((job.x>>4)!=chosen.x||(job.z>>4)!=chosen.z)continue;
                    int quantum=0;
                    while(visits<SCAN_BUDGET&&ops.size()<OP_BUDGET&&quantum<8&&job.phase<5) {
                        GroundOp op=step(chosen,job,candidate.probe);visits++;quantum++;maintenanceVisits++;if(op!=null)ops.add(op);
                    }
                    if(job.phase==5&&chosen.migrated.contains(columnKey(job.x,job.z))&&ops.stream().noneMatch(op->op.job==job))removeJob(job);
                    if(visits>=SCAN_BUDGET||ops.size()>=OP_BUDGET)break;
                }
                for(Selection candidate:sampled)if(jobs.get(columnKey(candidate.job.x,candidate.job.z))==candidate.job)enqueue(candidate.job);
                if(!ops.isEmpty()){plan=new GroundPlan(chosen,++chosen.sequence,ops);writing=append(chosen,record(plan,false));}
                else if(!chosen.releases.isEmpty()||chosen.clearQueued||chosen.clearRequested&&loaded(chosen.x<<4,chosen.z<<4))metadata(chosen);
            }catch(RuntimeException failure){error=failure.toString();Passthrough.LOG.warn("generated ground held: {}",error);}
        }
        void stop(){
            stopped=true;jobs.clear();
            // clearQueued may already have moved into a prepare without a durable commit.
            GroundChunk inFlightClear=null;
            if(plan!=null)for(GroundOp op:plan.ops)if(op.kind.equals("clear_request")){inFlightClear=plan.chunk;break;}
            // Normal block changes already happened. Persist their metadata relinquishment
            // before normal server save finishes; this stop path never mutates a world block.
            for(GroundChunk chunk:chunks.values()) {
                List<GroundOp> batch=new ArrayList<>();
                for(GroundOp op:chunk.releases.values()) {
                    op.applied=true;batch.add(op);
                    if(batch.size()==OP_BUDGET){stopReleases(chunk,batch);batch=new ArrayList<>();}
                }
                if(!batch.isEmpty())stopReleases(chunk,batch);
                if(chunk.clearSeen!=clearEpoch||chunk.clearQueued||chunk==inFlightClear) {
                    GroundOp marker=new GroundOp("clear_request",new BlockPos(chunk.x<<4,level.getMinY(),chunk.z<<4),"metadata","registered_ground_clear_request",null);
                    marker.applied=true;stopReleases(chunk,List.of(marker));
                }
                chunk.releases.clear();
            }
            clearQueues();io.shutdown();
            try {
                if(!io.awaitTermination(2,java.util.concurrent.TimeUnit.SECONDS))Passthrough.LOG.warn("ground journal stop remains pending; prepared intents never auto-apply");
            }catch(InterruptedException interrupted){Thread.currentThread().interrupt();}
        }
        private void stopReleases(GroundChunk chunk,List<GroundOp> ops) {
            GroundPlan metadata=new GroundPlan(chunk,++chunk.sequence,ops);
            JsonObject before=record(metadata,false),after=record(metadata,true);
            byte[] bytes=(before.toString()+"\n"+after.toString()+"\n").getBytes(StandardCharsets.UTF_8);
            if(bytes.length>262144)throw new IllegalStateException("Ground stop metadata record limit");
            appendBytes(chunk,bytes);
        }
        JsonObject status() {
            JsonObject r=new JsonObject();r.addProperty("eligible_overlay",eligible);r.addProperty("actual_mc_save_path",savePath);
            r.addProperty("dimension","minecraft:overworld");r.addProperty("world_seed",seed);r.addProperty("pending_columns",jobs.size());r.addProperty("cached_chunks",chunks.size());
            r.addProperty("placed_from_air",placedCount);r.addProperty("removed_registered_support",removedOwned);r.addProperty("legacy_unregistered_removed",migratedRemoved);
            r.addProperty("legacy_unregistered_adopted",migratedAdopted);r.addProperty("skipped_changed_or_unloaded",skipped);r.addProperty("queue_rejected",queueRejected);
            r.addProperty("last_tick_maintenance_visits",maintenanceVisits);r.addProperty("last_tick_selector_visits",selectorVisits);
            r.addProperty("last_tick_player_visits",playerVisits);r.addProperty("last_tick_cache_visits",cacheVisits);
            r.addProperty("maintenance_budget",SCAN_BUDGET);r.addProperty("job_selector_budget",SELECT_BUDGET);r.addProperty("cache_probe_budget",CACHE_PROBE_BUDGET);
            r.addProperty("phase",error!=null?"held":writing!=null?committing?"commit_pending":"intent_pending":reading!=null||readChunk!=null?"local_chunk_registry_loading":"ready_for_measured_columns");
            if(error!=null)r.addProperty("error",error);return r;
        }
        private final class GroundChunk {
            final int x,z;final Path path;final CompleteLineJournal reader;
            final Map<BlockPos,String> owned=new HashMap<>();final Set<Long> migrated=new HashSet<>();
            final NavigableMap<Long,NavigableMap<Integer,String>> ownedColumns=new TreeMap<>();
            final Map<Long,NavigableSet<Integer>> uncertainColumns=new HashMap<>();
            final Map<Long,JsonArray> prepared=new HashMap<>();final Map<BlockPos,Long> resolved=new HashMap<>();final Set<BlockPos> unconfirmed=new HashSet<>();
            final LinkedHashMap<BlockPos,GroundOp> releases=new LinkedHashMap<>();
            boolean ready,clearRequested,metadataQueued,clearQueued,finishing,clearPassDone;long sequence,clearSeen;
            Long clearColumn;int clearY=Integer.MIN_VALUE;
            java.util.Iterator<Map.Entry<Long,JsonArray>> finishIterator;Map.Entry<Long,JsonArray> finishEntry;int finishIndex;
            GroundChunk(int x,int z){this.x=x;this.z=z;path=root.resolve("c_"+x+"_"+z+".jsonl");reader=new CompleteLineJournal(path,131072);}
            void putOwned(BlockPos pos,String origin){owned.put(pos,origin);ownedColumns.computeIfAbsent(columnKey(pos.getX(),pos.getZ()),ignored->new TreeMap<>()).put(pos.getY(),origin);}
            String removeOwned(BlockPos pos){
                String old=owned.remove(pos);long key=columnKey(pos.getX(),pos.getZ());NavigableMap<Integer,String> column=ownedColumns.get(key);
                if(column!=null){column.remove(pos.getY());if(column.isEmpty())ownedColumns.remove(key);}return old;
            }
            void addUnconfirmed(BlockPos pos){unconfirmed.add(pos);uncertainColumns.computeIfAbsent(columnKey(pos.getX(),pos.getZ()),ignored->new TreeSet<>()).add(pos.getY());}
            boolean removeUnconfirmed(BlockPos pos){
                boolean old=unconfirmed.remove(pos);long key=columnKey(pos.getX(),pos.getZ());NavigableSet<Integer> column=uncertainColumns.get(key);
                if(column!=null){column.remove(pos.getY());if(column.isEmpty())uncertainColumns.remove(key);}return old;
            }
            Integer nextY(long column,int after){
                NavigableMap<Integer,String> actual=ownedColumns.get(column);NavigableSet<Integer> uncertain=uncertainColumns.get(column);
                Integer a=actual==null?null:actual.higherKey(after),b=uncertain==null?null:uncertain.higher(after);
                // Keep the nullable frontier boxed until both candidates exist.
                // A mixed Integer/int ternary unboxes null even on the null branch.
                if(a==null)return b;
                if(b==null)return a;
                return Math.min(a.intValue(),b.intValue());
            }
            BlockPos nextClear(){
                if(clearColumn==null){clearColumn=ownedColumns.isEmpty()?null:ownedColumns.firstKey();clearY=Integer.MIN_VALUE;}
                if(clearColumn==null){clearPassDone=true;return null;}
                NavigableMap<Integer,String> column=ownedColumns.get(clearColumn);Integer y=column==null?null:column.higherKey(clearY);
                if(y==null){clearColumn=ownedColumns.higherKey(clearColumn);clearY=Integer.MIN_VALUE;if(clearColumn==null)clearPassDone=true;return null;}
                clearY=y;return new BlockPos((int)(clearColumn>>32),y,(int)(long)clearColumn);
            }
        }
        private static final class GroundJob {
            final int x,z;int bottom,top,y,phase,priorityStage,priorityRoof,cleanupY,nearBand;long version;boolean doneSubmitted,prioritySet;
            GroundJob previous,next;GroundQueue queue;
            GroundJob(int x,int z,int bottom,int top){this.x=x;this.z=z;reset(bottom,top);}
            void reset(int bottom,int top){this.bottom=bottom;this.top=top;y=top;phase=0;priorityStage=0;priorityRoof=top;prioritySet=false;cleanupY=Integer.MIN_VALUE;doneSubmitted=false;version++;}
        }
        private static final class GroundQueue {
            GroundJob head,tail;
            void add(GroundJob job){if(job.queue!=null)job.queue.remove(job);job.queue=this;job.previous=tail;job.next=null;if(tail!=null)tail.next=job;else head=job;tail=job;}
            GroundJob poll(){GroundJob job=head;if(job!=null)remove(job);return job;}
            void remove(GroundJob job){if(job.queue!=this)return;if(job.previous!=null)job.previous.next=job.next;else head=job.next;if(job.next!=null)job.next.previous=job.previous;else tail=job.previous;job.previous=job.next=null;job.queue=null;}
            void clear(){head=tail=null;}
        }
        private static final class PlayerBucket {PlayerCell head;}
        private final class PlayerCell {
            final ServerPlayer player;long key;PlayerBucket bucket;PlayerCell previous,next,clockPrevious,clockNext;boolean active=true;
            PlayerCell(ServerPlayer player,long key,PlayerBucket bucket){this.player=player;this.key=key;this.bucket=bucket;}
            void unlinkBucket(){if(previous!=null)previous.next=next;else bucket.head=next;if(next!=null)next.previous=previous;previous=next=null;if(bucket.head==null)playerBuckets.remove(key,bucket);}
            void move(long key,PlayerBucket bucket){unlinkBucket();this.key=key;this.bucket=bucket;next=bucket.head;if(next!=null)next.previous=this;bucket.head=this;}
            void linkClock(){clockPrevious=playerClockTail;clockNext=null;if(playerClockTail!=null)playerClockTail.clockNext=this;else playerClockHead=this;playerClockTail=this;}
            void unlinkClock(){if(clockPrevious!=null)clockPrevious.clockNext=clockNext;else playerClockHead=clockNext;if(clockNext!=null)clockNext.clockPrevious=clockPrevious;else playerClockTail=clockPrevious;clockPrevious=clockNext=null;}
            void unlink(){if(!active)return;unlinkBucket();unlinkClock();active=false;}
        }
        private record LocalProbe(ServerPlayer player,double distance){}
        private record Selection(GroundJob job,LocalProbe probe){}
        private static final class GroundOp {
            final String kind,before,origin,after;final BlockPos pos;final GroundJob job;final long version;final int bottom,top;
            boolean applied,blockMutated;
            GroundOp(String kind,BlockPos pos,String before,String origin,GroundJob job) {
                this.kind=kind;this.pos=pos;this.before=before;this.origin=origin;this.job=job;version=job==null?0:job.version;bottom=job==null?0:job.bottom;top=job==null?0:job.top;
                after=kind.equals("place")?Blocks.BARRIER.defaultBlockState().toString():kind.startsWith("remove_")?Blocks.AIR.defaultBlockState().toString():before;
            }
        }
        private record ReadSlice(List<String> lines,boolean end,boolean torn){}
        private record GroundPlan(GroundChunk chunk,long sequence,List<GroundOp> ops){}
    }

}
