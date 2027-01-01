#!/usr/bin/env node
/**
 * Servidor local de controle Minecraft (Mineflayer) para a AIRI.
 * Escuta estritamente em 127.0.0.1:17868 — zero exposição na rede.
 */
import http from "node:http";
import { createRequire } from "node:module";
import path from "node:path";

const mcDir =
  process.env.AIRI_MINECRAFT_DIR ||
  path.join(process.env.XDG_DATA_HOME || path.join(process.env.HOME || "", ".local/share"), "airi-minecraft");

const require = createRequire(path.join(mcDir, "package.json"));
const mineflayer = require("mineflayer");
const { pathfinder, Movements, goals } = require("mineflayer-pathfinder");
const { plugin: pvp } = require("mineflayer-pvp");
const { plugin: collectBlock } = require("mineflayer-collectblock");
const mcDataLoader = require("minecraft-data");

const HOST = process.env.AIRI_MC_HTTP_HOST || "127.0.0.1";
const PORT = Number(process.env.AIRI_MC_HTTP_PORT || "17868");

const BLOCK_ALIASES = {
  madeira: ["oak_log", "birch_log", "spruce_log", "jungle_log", "acacia_log", "dark_oak_log", "cherry_log", "mangrove_log"],
  wood: ["oak_log", "birch_log", "spruce_log", "jungle_log", "acacia_log", "dark_oak_log"],
  log: ["oak_log", "birch_log", "spruce_log", "jungle_log", "acacia_log", "dark_oak_log"],
  pedra: ["stone", "cobblestone", "deepslate"],
  carvao: ["coal_ore", "deepslate_coal_ore"],
  carvão: ["coal_ore", "deepslate_coal_ore"],
  ferro: ["iron_ore", "deepslate_iron_ore"],
  ouro: ["gold_ore", "deepslate_gold_ore"],
  diamante: ["diamond_ore", "deepslate_diamond_ore"],
  cobre: ["copper_ore", "deepslate_copper_ore"],
  terra: ["dirt", "grass_block"],
  areia: ["sand"],
};

const CRAFT_ALIASES = {
  mesa: "crafting_table",
  "mesa de craft": "crafting_table",
  "mesa_de_craft": "crafting_table",
  bancada: "crafting_table",
  "graphic table": "crafting_table",
  "crafting table": "crafting_table",
  tabua: "planks",
  tabuas: "planks",
  tábua: "planks",
  tábuas: "planks",
  madeira_refinada: "planks",
  graveto: "stick",
  gravetos: "stick",
  sticks: "stick",
  picareta: "wooden_pickaxe",
  "picareta de madeira": "wooden_pickaxe",
  "picareta de pedra": "stone_pickaxe",
  "picareta de ferro": "iron_pickaxe",
  espada: "wooden_sword",
  "espada de madeira": "wooden_sword",
  "espada de pedra": "stone_sword",
  "espada de ferro": "iron_sword",
  machado: "wooden_axe",
  "machado de madeira": "wooden_axe",
  "machado de pedra": "stone_axe",
  pa: "wooden_shovel",
  pá: "wooden_shovel",
  tocha: "torch",
  tochas: "torch",
  fornalha: "furnace",
  bau: "chest",
  baú: "chest",
  cama: "white_bed",
};

async function placeBlockNearby(itemName) {
  const item = bot.inventory.items().find((i) => i.name === itemName || i.name.includes(itemName));
  if (!item) throw new Error(`Não tenho '${itemName}' no inventário para colocar.`);
  const basePos = bot.entity.position.floored();
  const offsets = [
    [1, 0], [-1, 0], [0, 1], [0, -1],
    [2, 0], [-2, 0], [0, 2], [0, -2],
    [1, 1], [-1, -1], [1, -1], [-1, 1],
  ];
  for (const [dx, dz] of offsets) {
    for (const dy of [0, -1, 1]) {
      const ground = bot.blockAt(basePos.offset(dx, dy - 1, dz));
      const space = bot.blockAt(basePos.offset(dx, dy, dz));
      if (ground && ground.boundingBox === "block" && space && space.name === "air") {
        await bot.equip(item, "hand");
        await bot.placeBlock(ground, { x: 0, y: 1, z: 0 });
        return bot.blockAt(basePos.offset(dx, dy, dz));
      }
    }
  }
  throw new Error(`Não achei espaço livre ao meu redor para colocar ${item.name}.`);
}

let bot = null;
let currentTask = "parada";
let serverInfo = null;
let lastError = null;
const chatLog = [];

function pushChat(sender, message) {
  chatLog.push({
    at: new Date().toLocaleTimeString("pt-BR", { hour12: false }),
    sender,
    message,
  });
  if (chatLog.length > 20) chatLog.shift();
}

function isConnected() {
  return Boolean(bot && bot._client && !bot._client.ended && bot.entity);
}

function stopActions() {
  if (!bot) return;
  try {
    bot.pathfinder?.stop();
    bot.pathfinder?.setGoal(null);
  } catch {}
  try {
    bot.pvp?.stop();
  } catch {}
  try {
    bot.stopDigging?.();
  } catch {}
  try {
    bot.clearControlStates?.();
  } catch {}
  currentTask = "parada";
}

function disconnectBot() {
  if (!bot) return;
  stopActions();
  const old = bot;
  bot = null;
  serverInfo = null;
  currentTask = "desconectada";
  try {
    old.quit("Desconectada pela AIRI");
  } catch {}
}

function getMovements() {
  const mcData = mcDataLoader(bot.version);
  const mv = new Movements(bot, mcData);
  mv.canDig = true;
  mv.allow1by1towers = true;
  return mv;
}

function findPlayerEntity(targetName) {
  const players = Object.values(bot.players || {}).filter(
    (p) => p && p.username !== bot.username && p.entity
  );
  if (!players.length) return null;
  if (targetName) {
    const q = targetName.toLowerCase();
    const match = players.find((p) => p.username.toLowerCase().includes(q));
    if (match) return match;
  }
  players.sort(
    (a, b) =>
      bot.entity.position.distanceTo(a.entity.position) -
      bot.entity.position.distanceTo(b.entity.position)
  );
  return players[0];
}

function findHostileEntity(targetName) {
  const q = (targetName || "").toLowerCase();
  const entities = Object.values(bot.entities || {}).filter((e) => {
    if (!e || e === bot.entity || !e.position) return false;
    if (bot.entity.position.distanceTo(e.position) > 24) return false;
    const name = (e.name || e.displayName || "").toLowerCase();
    if (q) return name.includes(q);
    return e.type === "hostile" || e.type === "mob" && ["zombie", "skeleton", "creeper", "spider", "enderman", "witch", "pillager", "drowned", "husk", "stray", "phantom", "slime"].some((m) => name.includes(m));
  });
  if (!entities.length) return null;
  entities.sort(
    (a, b) =>
      bot.entity.position.distanceTo(a.position) -
      bot.entity.position.distanceTo(b.position)
  );
  return entities[0];
}

async function equipBestWeapon() {
  if (!bot) return;
  const order = ["netherite_sword", "diamond_sword", "iron_sword", "stone_sword", "wooden_sword", "diamond_axe", "iron_axe", "stone_axe", "wooden_axe"];
  const items = bot.inventory.items();
  for (const name of order) {
    const found = items.find((i) => i.name === name);
    if (found) {
      await bot.equip(found, "hand");
      return found.name;
    }
  }
  return null;
}

async function connectBot({ host = "127.0.0.1", port = 25565, username = "Iru", version = undefined }) {
  disconnectBot();
  lastError = null;
  chatLog.length = 0;

  const opts = {
    host: String(host || "127.0.0.1"),
    port: Number(port || 25565),
    username: String(username || "Iru").slice(0, 16),
    auth: "offline",
    // 4 chunks ("short"): leve na CPU mas suficiente pro pathfinder enxergar terreno e andar sem travar.
    viewDistance: "short",
  };
  if (version && String(version).trim()) {
    opts.version = String(version).trim();
  }

  return await new Promise((resolve, reject) => {
    let settled = false;
    const timer = setTimeout(() => {
      if (!settled) {
        settled = true;
        disconnectBot();
        reject(new Error(`Tempo esgotado conectando em ${opts.host}:${opts.port}. Confirme se o mundo está aberto para LAN (Open to LAN) ou o servidor está online.`));
      }
    }, 15000);

    const b = mineflayer.createBot(opts);
    b.loadPlugin(pathfinder);
    b.loadPlugin(pvp);
    b.loadPlugin(collectBlock);

    b.once("spawn", () => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      bot = b;
      serverInfo = { host: opts.host, port: opts.port, username: b.username, version: b.version };
      currentTask = "pronta no mundo";
      b.pathfinder.setMovements(getMovements());
      resolve({
        ok: true,
        message: `Conectada no Minecraft (${opts.host}:${opts.port}, versão ${b.version}) como '${b.username}' na posição (${Math.round(b.entity.position.x)}, ${Math.round(b.entity.position.y)}, ${Math.round(b.entity.position.z)}).`,
        server: serverInfo,
      });
    });

    b.on("chat", (user, msg) => {
      if (user !== b.username) pushChat(user, msg);
    });

    b.on("kicked", (reason) => {
      const msg = typeof reason === "string" ? reason : JSON.stringify(reason);
      lastError = `Expulsa do servidor: ${msg}`;
      if (!settled) {
        settled = true;
        clearTimeout(timer);
        reject(new Error(lastError));
      }
      if (bot === b) {
        bot = null;
        currentTask = "desconectada";
      }
    });

    b.on("error", (err) => {
      lastError = err?.message || String(err);
      if (!settled) {
        settled = true;
        clearTimeout(timer);
        reject(new Error(`Erro ao conectar em ${opts.host}:${opts.port}: ${lastError}`));
      }
    });

    b.on("end", () => {
      if (bot === b) {
        bot = null;
        currentTask = "desconectada";
      }
    });
  });
}

function getStatus() {
  if (!isConnected()) {
    return {
      connected: false,
      lastError,
      message: "Não estou conectada a nenhum mundo do Minecraft no momento.",
    };
  }
  const pos = bot.entity.position;
  const players = Object.values(bot.players || {})
    .filter((p) => p && p.username !== bot.username)
    .map((p) => ({
      username: p.username,
      distance: p.entity ? Number(pos.distanceTo(p.entity.position).toFixed(1)) : null,
    }));

  const nearbyMobs = Object.values(bot.entities || {})
    .filter((e) => e && e !== bot.entity && e.position && e.type !== "player" && pos.distanceTo(e.position) <= 16)
    .sort((a, b) => pos.distanceTo(a.position) - pos.distanceTo(b.position))
    .slice(0, 8)
    .map((e) => `${e.name || e.displayName || "mob"} (${pos.distanceTo(e.position).toFixed(1)}m)`);

  const invMap = new Map();
  for (const it of bot.inventory.items()) {
    invMap.set(it.name, (invMap.get(it.name) || 0) + it.count);
  }
  const inventory = [...invMap.entries()].map(([name, count]) => `${name} x${count}`);

  return {
    connected: true,
    server: serverInfo,
    task: currentTask,
    health: Math.round(bot.health),
    food: Math.round(bot.food),
    position: { x: Math.round(pos.x), y: Math.round(pos.y), z: Math.round(pos.z) },
    isDay: bot.time?.isDay ?? null,
    players,
    nearbyMobs,
    inventory,
    recentChat: chatLog.slice(-8),
  };
}

async function runAction({ action, target = "", count = 4, x = null, y = null, z = null }) {
  if (!isConnected()) {
    throw new Error("Não estou conectada ao Minecraft. Use mc_connect primeiro.");
  }

  switch (action) {
    case "stop": {
      stopActions();
      return "Parei todas as ações no Minecraft.";
    }
    case "chat": {
      const msg = String(target || "").trim().slice(0, 220);
      if (!msg) throw new Error("Informe a mensagem em 'target'.");
      bot.chat(msg);
      pushChat(bot.username, msg);
      return `Enviei no chat do Minecraft: "${msg}"`;
    }
    case "jump": {
      bot.setControlState("jump", true);
      setTimeout(() => bot?.setControlState("jump", false), 350);
      return "Dei um pulo no Minecraft!";
    }
    case "follow": {
      const p = findPlayerEntity(target);
      if (!p) throw new Error(`Não encontrei o jogador '${target || "próximo"}' por perto.`);
      stopActions();
      bot.pathfinder.setMovements(getMovements());
      bot.pathfinder.setGoal(new goals.GoalFollow(p.entity, 2), true);
      currentTask = `seguindo ${p.username}`;
      return `Agora estou seguindo ${p.username}!`;
    }
    case "come": {
      const p = findPlayerEntity(target);
      if (!p) throw new Error(`Não encontrei o jogador '${target || "próximo"}' por perto.`);
      stopActions();
      bot.pathfinder.setMovements(getMovements());
      const ep = p.entity.position;
      bot.pathfinder.setGoal(new goals.GoalNear(ep.x, ep.y, ep.z, 2), false);
      currentTask = `indo até ${p.username}`;
      return `Indo até ${p.username} (${Math.round(ep.x)}, ${Math.round(ep.y)}, ${Math.round(ep.z)})!`;
    }
    case "goto": {
      if (x === null || y === null || z === null) {
        throw new Error("Informe as coordenadas x, y e z para goto.");
      }
      stopActions();
      bot.pathfinder.setMovements(getMovements());
      bot.pathfinder.setGoal(new goals.GoalBlock(Number(x), Number(y), Number(z)), false);
      currentTask = `indo para (${x}, ${y}, ${z})`;
      return `Indo para as coordenadas (${x}, ${y}, ${z}).`;
    }
    case "attack": {
      const mob = findHostileEntity(target);
      if (!mob) throw new Error(`Nenhum mob${target ? ` '${target}'` : " hostil"} encontrado por perto.`);
      stopActions();
      const weapon = await equipBestWeapon();
      bot.pvp.attack(mob);
      const mname = mob.name || mob.displayName || "mob";
      currentTask = `atacando ${mname}`;
      return `Atacando ${mname}${weapon ? ` com ${weapon}` : ""}!`;
    }
    case "mine": {
      const q = String(target || "").trim().toLowerCase();
      if (!q) throw new Error("Informe qual bloco minerar em 'target' (ex.: madeira, stone, iron_ore).");
      const mcData = mcDataLoader(bot.version);
      const candidates = BLOCK_ALIASES[q] || [q];
      const blockIds = [];
      for (const cname of candidates) {
        const b = mcData.blocksByName[cname];
        if (b) blockIds.push(b.id);
      }
      if (!blockIds.length) {
        for (const [bname, bobj] of Object.entries(mcData.blocksByName)) {
          if (bname.includes(q)) blockIds.push(bobj.id);
        }
      }
      if (!blockIds.length) throw new Error(`Bloco '${target}' não reconhecido na versão ${bot.version}.`);

      const maxCount = Math.max(1, Math.min(16, Number(count || 4)));
      const found = bot.findBlocks({ matching: blockIds, maxDistance: 32, count: maxCount });
      if (!found.length) throw new Error(`Não encontrei '${target}' em um raio de 32 blocos.`);

      stopActions();
      const targets = found.map((p) => bot.blockAt(p)).filter(Boolean);
      currentTask = `minerando ${target} (${targets.length} blocos)`;
      bot.collectBlock.collect(targets).then(
        () => {
          if (currentTask.startsWith("minerando")) currentTask = "parada";
        },
        () => {
          if (currentTask.startsWith("minerando")) currentTask = "parada";
        }
      );
      return `Comecei a coletar ${targets.length} bloco(s) de ${target}!`;
    }
    case "equip": {
      const q = String(target || "").trim().toLowerCase();
      if (!q) {
        const w = await equipBestWeapon();
        return w ? `Equipei ${w}.` : "Não encontrei arma/ferramenta no inventário.";
      }
      const item = bot.inventory.items().find((i) => i.name.toLowerCase().includes(q));
      if (!item) throw new Error(`Item '${target}' não encontrado no inventário.`);
      await bot.equip(item, "hand");
      return `Equipei ${item.name} na mão.`;
    }
    case "drop": {
      const q = String(target || "").trim().toLowerCase();
      const items = bot.inventory.items();
      const item = q ? items.find((i) => i.name.toLowerCase().includes(q)) : items[0];
      if (!item) throw new Error(`Nenhum item${q ? ` '${target}'` : ""} no inventário para soltar.`);
      await bot.tossStack(item);
      return `Soltei ${item.name} x${item.count} no chão para você.`;
    }
    case "craft": {
      const rawQ = String(target || "").trim().toLowerCase();
      if (!rawQ) throw new Error("Informe o item para craftar em 'target' (ex.: mesa, crafting_table, tabuas, graveto, picareta, espada, tocha).");
      const mcData = mcDataLoader(bot.version);
      let itemName = CRAFT_ALIASES[rawQ] || rawQ.replace(/\s+/g, "_");
      const wantCount = Math.max(1, Math.min(32, Number(count || 1)));

      // Se pediu "planks" / "tabuas", escolhe automaticamente o tipo de madeira que ela tem no inventário.
      if (itemName === "planks") {
        const logItem = bot.inventory.items().find((i) => i.name.endsWith("_log"));
        if (logItem) {
          itemName = logItem.name.replace(/_log$/, "_planks");
        } else {
          itemName = "oak_planks";
        }
      }

      // Se pediu crafting_table (ou graveto/ferramenta) e só tem troncos sem tábuas, converte 1 tronco em 4 tábuas antes.
      const hasPlanks = bot.inventory.items().some((i) => i.name.endsWith("_planks"));
      if (!hasPlanks && (itemName === "crafting_table" || itemName === "stick" || itemName.startsWith("wooden_"))) {
        const logItem = bot.inventory.items().find((i) => i.name.endsWith("_log"));
        if (logItem) {
          const plankName = logItem.name.replace(/_log$/, "_planks");
          const plankDef = mcData.itemsByName[plankName];
          if (plankDef) {
            const pRec = bot.recipesFor(plankDef.id, null, 1, null)[0];
            if (pRec) await bot.craft(pRec, 1, null);
          }
        }
      }

      let itemDef = mcData.itemsByName[itemName];
      if (!itemDef) {
        const matchKey = Object.keys(mcData.itemsByName).find((k) => k.includes(itemName));
        if (matchKey) {
          itemName = matchKey;
          itemDef = mcData.itemsByName[matchKey];
        }
      }
      if (!itemDef) throw new Error(`Item '${target}' não reconhecido na versão ${bot.version}.`);

      // Tenta receita na mão (2x2) primeiro.
      let tableBlock = null;
      let recipes = bot.recipesFor(itemDef.id, null, 1, null);
      if (!recipes.length) {
        // Precisa de crafting_table (3x3): procura uma por perto ou coloca a que tiver no inventário.
        const tableId = mcData.blocksByName.crafting_table?.id;
        if (tableId) {
          tableBlock = bot.findBlock({ matching: tableId, maxDistance: 6 });
          if (!tableBlock && bot.inventory.items().some((i) => i.name === "crafting_table")) {
            tableBlock = await placeBlockNearby("crafting_table");
          }
        }
        if (tableBlock) {
          recipes = bot.recipesFor(itemDef.id, null, 1, tableBlock);
        }
      }

      if (!recipes.length) {
        throw new Error(
          `Não tenho ingredientes${tableBlock ? "" : " (ou falta uma crafting_table por perto)"} para craftar '${itemName}'.`
        );
      }

      stopActions();
      currentTask = `craftando ${itemName}`;
      await bot.craft(recipes[0], wantCount, tableBlock);
      currentTask = "parada";
      return `Craftei ${itemName} (x${wantCount}) com sucesso!`;
    }
    case "place": {
      const rawQ = String(target || "").trim().toLowerCase();
      if (!rawQ) throw new Error("Informe qual bloco colocar em 'target' (ex.: mesa, crafting_table, tocha, fornalha).");
      const itemName = CRAFT_ALIASES[rawQ] || rawQ.replace(/\s+/g, "_");
      stopActions();
      await placeBlockNearby(itemName);
      return `Coloquei ${itemName} no chão pertinho de mim!`;
    }
    case "eat": {
      const mcData = mcDataLoader(bot.version);
      const food = bot.inventory.items().find((i) => mcData.foodsByName[i.name]);
      if (!food) throw new Error("Não tenho comida no inventário.");
      await bot.equip(food, "hand");
      await bot.consume();
      return `Comi ${food.name}! Fome agora: ${Math.round(bot.food)}/20.`;
    }
    default:
      throw new Error(`Ação Minecraft desconhecida: ${action}`);
  }
}

function sendJson(res, status, obj) {
  const raw = Buffer.from(JSON.stringify(obj));
  res.writeHead(status, {
    "Content-Type": "application/json; charset=utf-8",
    "Content-Length": raw.length,
  });
  res.end(raw);
}

function readJson(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    req.on("data", (c) => chunks.push(c));
    req.on("end", () => {
      try {
        const str = Buffer.concat(chunks).toString("utf8").trim();
        resolve(str ? JSON.parse(str) : {});
      } catch (e) {
        reject(e);
      }
    });
    req.on("error", reject);
  });
}

const server = http.createServer(async (req, res) => {
  try {
    if (req.method === "GET" && req.url === "/health") {
      return sendJson(res, 200, { ok: true, connected: isConnected(), server: serverInfo, task: currentTask });
    }
    if (req.method === "GET" && req.url === "/status") {
      return sendJson(res, 200, getStatus());
    }
    if (req.method === "POST" && req.url === "/connect") {
      const body = await readJson(req);
      const result = await connectBot(body);
      return sendJson(res, 200, result);
    }
    if (req.method === "POST" && req.url === "/disconnect") {
      disconnectBot();
      return sendJson(res, 200, { ok: true, message: "Desconectada do Minecraft." });
    }
    if (req.method === "POST" && req.url === "/action") {
      const body = await readJson(req);
      const message = await runAction(body);
      return sendJson(res, 200, { ok: true, message });
    }
    return sendJson(res, 404, { ok: false, error: "not found" });
  } catch (err) {
    return sendJson(res, 500, { ok: false, error: err?.message || String(err) });
  }
});

process.on("SIGTERM", () => {
  disconnectBot();
  process.exit(0);
});
process.on("SIGINT", () => {
  disconnectBot();
  process.exit(0);
});

server.listen(PORT, HOST, () => {
  console.error(`[airi-minecraft] Pronto em http://${HOST}:${PORT}`);
});
