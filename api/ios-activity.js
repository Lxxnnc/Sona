// Accepts small, strictly typed BitChord activity reports and returns no visitor data.
const { recordUsage } = require(process.cwd() + "/server/usage.js");

function valid(report) {
  return report && typeof report === "object" && Object.keys(report).length === 6 &&
    typeof report.id === "string" &&
    /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i.test(report.id) &&
    typeof report.version === "string" && /^\d{1,5}(\.\d{1,5}){0,2}$/.test(report.version) &&
    ["iPhone", "iPad"].includes(report.device) &&
    typeof report.open === "boolean" && typeof report.first === "boolean" &&
    typeof report.simulator === "boolean";
}

module.exports = async function activity(req, res) {
  res.setHeader("Cache-Control", "no-store");
  if (req.method !== "POST") return res.status(405).end();
  if (Number(req.headers["content-length"]) > 512) return res.status(413).end();
  if (req.headers["content-type"]?.split(";")[0] !== "application/json") return res.status(415).end();
  try {
    const report = req.body;
    if (!valid(report)) return res.status(400).end();
    const address = req.headers["x-vercel-forwarded-for"] || req.socket.remoteAddress;
    const accepted = await recordUsage(report, address);
    return res.status(accepted ? 204 : 429).end();
  } catch (error) {
    if (error instanceof SyntaxError) return res.status(400).end();
    console.error("Could not record app activity", error.name);
    return res.status(503).end();
  }
};
