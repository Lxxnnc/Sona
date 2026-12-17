// Stores opt-in iOS activity as expiring daily records in the production Redis integration.
const { createHmac } = require("node:crypto");

const day = 86400;
const days = 30;
const liveSeconds = 390;

function digest(value) {
  const salt = process.env.BITCHORD_ANALYTICS_SALT;
  if (!salt) throw new Error("Analytics unavailable");
  return createHmac("sha256", salt).update(value).digest("hex").slice(0, 32);
}

async function redis(command) {
  try {
    const url = process.env.KV_REST_API_URL;
    const token = process.env.KV_REST_API_TOKEN;
    if (!url || !token) throw new Error("Missing configuration");
    const response = await fetch(url, {
      method: "POST", redirect: "error", signal: AbortSignal.timeout(6000),
      headers: { Authorization: "Bearer " + token, "Content-Type": "application/json" },
      body: JSON.stringify(command),
    });
    if (!response.ok) throw new Error("Redis request failed");
    const reply = await response.json();
    if (reply.error || !Object.hasOwn(reply, "result")) throw new Error("Redis command failed");
    return reply.result;
  } catch (error) {
    console.error("Activity storage unavailable", error.name);
    throw error;
  }
}

// A close changes only the live count. Keep the first-report marker across repeat opens.
const record = `
  local rate = redis.call('INCR', KEYS[3])
  if rate == 1 then redis.call('EXPIRE', KEYS[3], 60) end
  if rate > 120 then return 0 end
  local id, now = ARGV[1], tonumber(ARGV[2])
  redis.call('ZREMRANGEBYSCORE', KEYS[1], '-inf', now - tonumber(ARGV[3]))
  if ARGV[4] == '0' then
    redis.call('ZREM', KEYS[1], id)
    return 1
  end
  redis.call('ZADD', KEYS[1], now, id)
  redis.call('EXPIRE', KEYS[1], ARGV[3])
  local old = redis.call('HGET', KEYS[2], id)
  local first = old and string.sub(old, 1, 1) or ARGV[5]
  redis.call('HSET', KEYS[2], id, first .. ARGV[6])
  redis.call('EXPIREAT', KEYS[2], ARGV[7])
  return 1
`;

function recordUsage(report, address) {
  const now = Math.floor(Date.now() / 1000);
  const today = Math.floor(now / day);
  const prefix = report.simulator ? "sim:" : "ios:";
  return redis(["EVAL", record, 3, prefix + "live", prefix + today,
    "rate:" + digest("network:" + address), digest(prefix + report.id.toLowerCase()),
    now, liveSeconds, Number(report.open), Number(report.first),
    report.device + "/" + report.version, (today + days) * day]);
}

// Return aggregates only. Read newest days first so each participant's latest version wins.
const aggregate = `
  local seen, versions, devices, active, daily = {}, {}, {}, {}, {}
  local total, joined = 0, 0
  for i = 2, #KEYS do
    local entries = redis.call('HGETALL', KEYS[i])
    local new = 0
    for j = 1, #entries, 2 do
      local id, value = entries[j], entries[j+1]
      if string.sub(value, 1, 1) == '1' then new = new + 1 end
      if not seen[id] then
        local device, version = string.match(value, '^.([^/]+)/(.+)$')
        devices[device] = (devices[device] or 0) + 1
        versions[version] = (versions[version] or 0) + 1
        seen[id] = true
        total = total + 1
      end
    end
    joined = joined + new
    daily[i-1] = {#entries / 2, new}
    active[i-1] = total
  end
  local live = redis.call('ZCOUNT', KEYS[1], ARGV[1], '+inf')
  return cjson.encode({live=live, daily=daily, active=active, versions=versions, devices=devices, joined=joined})
`;

async function summary(simulator) {
  try {
    const now = Math.floor(Date.now() / 1000);
    const today = Math.floor(now / day);
    const prefix = simulator ? "sim:" : "ios:";
    const keys = Array.from({ length: days }, (_, i) => prefix + (today - i));
    const data = await redis(["EVAL", aggregate, keys.length + 1, prefix + "live", ...keys, now - liveSeconds + 1]);
    return { ...JSON.parse(data), today, day };
  } catch (error) {
    console.error("Activity summary unavailable", error.name);
    throw error;
  }
}

module.exports = { recordUsage, summary };
