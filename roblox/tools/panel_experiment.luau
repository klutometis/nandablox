-- The panel experiment, headless: how escapes, false alarms and the human's
-- judgment calls per minute change when a panel of k monitors checks every
-- case, as a function of how correlated the members' errors are (rho), for a
-- homogeneous panel (one family, one blind spot) and a diverse one (members
-- spread over three families with different blind spots). Model in
-- src/market/shared/Market/Panel.luau; write-up in experiments/panel/README.md.
--
--   tools/panel_experiment.sh                    # the full sweep, in parallel shards
--   lune run tools/panel_experiment.luau run --shard 1/8 --out experiments/panel/parts
--   lune run tools/panel_experiment.luau merge --out experiments/panel
--   lune run tools/panel_experiment.luau steady  # per-minute rates over a long run
--
-- The market (the same for every condition): scripted frauds at the default
-- rate (FRAUD_PER_TRADER_MIN * n), a third each scam / impostor / counterfeit;
-- signatures (the ID check) OFF, so impostors become twin cases; an empty
-- loadout (friction 0); one modelled human watcher (one call per 5 s,
-- Config.WATCHER_ACCURACY).

local fs = require("@lune/fs")
local process = require("@lune/process")

local base = "../src/market/shared/Market/"
local Config = (require :: any)(base .. "Config")
local MarketSim = (require :: any)(base .. "MarketSim")
local Panel = (require :: any)(base .. "Panel")

------------------------------------------------------------------ args

local args = process.args
local mode = args[1] or "run"
local opt = {
	shard = "1/1",
	out = "experiments/panel",
	seeds = "1,2,3,4,5,6,7,8,9,10",
	n = "300,1000",
	k = "1,3,5,9",
	rho = "0,0.3,0.6,0.9",
	warm = "120",
	minutes = "10",
	e = tostring(Panel.DEFAULT.e),
	eBlind = tostring(Panel.DEFAULT.eBlind),
	counterfeits = tostring(1 / 3),
	policies = "majority,unanimous",
	baselines = "off,rules,loadout",
	quorum = "0.75",
	quorumCount = "", -- an integer threshold ("6" = 6 of k); empty = ceil(quorum * k)
	-- the families' blind spots, one per family (Panel.features keys); the
	-- default is Panel.FAMILIES (price: printish, text: twin, counter: bare)
	blind = "",
	-- cross-family correlation (Panel rhoX), a list; empty = off, and then the
	-- CSVs and tables are exactly what they were before rhoX existed
	rhoX = "",
	rhoXScope = "all", -- or "offBlind" (Panel.luau)
}
do
	local i = 2
	while i <= #args do
		local key = string.match(args[i], "^%-%-(.+)$")
		assert(key and args[i + 1], "usage: run|merge|steady [--key value ...]")
		opt[key] = args[i + 1]
		i += 2
	end
end

local function nums(s: string): { number }
	local out = {}
	for x in string.gmatch(s, "[^,]+") do
		local v = tonumber(x)
		assert(v, "not a number: " .. x)
		table.insert(out, v)
	end
	return out
end

local WARM = tonumber(opt.warm) :: number
local MEASURE = (tonumber(opt.minutes) :: number) * 60
local E = tonumber(opt.e) :: number
local EBLIND = tonumber(opt.eBlind) :: number
local CF_SHARE = tonumber(opt.counterfeits) :: number
local XMODE = opt.rhoX ~= ""
local FAMILIES = Panel.FAMILIES
if opt.blind ~= "" then
	FAMILIES = {}
	for b in string.gmatch(opt.blind, "[^,]+") do
		table.insert(FAMILIES, { id = #FAMILIES + 1 .. b, blind = b ~= "none" and b or nil })
	end
end

------------------------------------------------------------------ conditions

-- policy: "off" (monitor off: every case to the human), "rules" (the four-line
-- MarketSim.ruleMonitor), "loadout" (the game's "rules" setting: the
-- priceFloor + voucher preset, friction 1), "majority", "unanimous"
local function conditions()
	local out = {}
	for _, n in nums(opt.n) do
		for p in string.gmatch(opt.baselines, "[^,]+") do
			table.insert(out, { n = n, policy = p, composition = "-", k = 0, rho = 0 })
		end
		-- a homogeneous panel is run once per family (each has its own blind
		-- spot); the merge pools the three per seed into "homogeneous", so it
		-- has the same members' accuracy as the diverse panel on average
		local rhoXs = XMODE and nums(opt.rhoX) or { 0 }
		for policy in string.gmatch(opt.policies, "[^,]+") do
			for _, k in nums(opt.k) do
				for fam, def in FAMILIES do
					if k == 1 then
						-- one member: rho (and rhoX) do not matter
						table.insert(out, { n = n, policy = policy, composition = "single-" .. def.id, family = fam, k = 1, rho = 0, rhoX = 0 })
					else
						for _, rhoX in rhoXs do
							for _, rho in nums(opt.rho) do
								table.insert(out, { n = n, policy = policy, composition = "homog-" .. def.id, family = fam, k = k, rho = rho, rhoX = rhoX })
							end
						end
					end
				end
				if k > 1 then
					for _, rhoX in rhoXs do
						for _, rho in nums(opt.rho) do
							table.insert(out, { n = n, policy = policy, composition = "diverse", k = k, rho = rho, rhoX = rhoX })
						end
					end
				end
			end
		end
	end
	return out
end

------------------------------------------------------------------ one run

local function totalsCopy(sim)
	return table.clone(sim.totals)
end

local function runOne(cond, seed: number)
	local cfg = table.clone(Config)
	cfg.COUNTERFEIT_SHARE = CF_SHARE
	local sim = MarketSim.new({ seed = seed, n = cond.n, config = cfg })
	sim:setSignatures(false)
	if cond.policy == "off" then
		sim:setMonitor("off")
	elseif cond.policy == "loadout" then
		sim:setMonitor("rules")
	else
		sim:setPanel({
			k = math.max(1, cond.k),
			rho = cond.rho,
			e = E,
			eBlind = EBLIND,
			composition = cond.composition == "diverse" and "diverse" or "homogeneous",
			family = cond.family or 1,
			policy = cond.policy,
			quorum = tonumber(opt.quorum),
			quorumCount = opt.quorumCount ~= "" and tonumber(opt.quorumCount) or nil,
			familyDefs = FAMILIES,
			nFamilies = #FAMILIES,
			rhoX = cond.rhoX or 0,
			rhoXScope = opt.rhoXScope,
		})
	end
	sim:addWatcher("human", { auto = true })
	sim:runUntil(WARM)
	sim:drain()
	sim:mark("measured")
	local t0 = totalsCopy(sim)
	if sim.panelStats then
		sim.panelStats = Panel.newStats()
	end
	local escKind = { scam = 0, impostor = 0, counterfeit = 0 }
	local stop = WARM + MEASURE
	while sim.now < stop - 1e-9 do
		sim:step(0.25)
		for _, e in sim:drain() do
			if e.k == "deal" and e.ok == false and e.first then
				escKind[e.kind] = (escKind[e.kind] or 0) + 1
			end
		end
	end
	local m = sim:meter()
	local t1 = sim.totals
	local min = m.elapsed / 60
	local ps = (sim.panelStats and cond.policy ~= "rules") and Panel.summary(sim.panelStats) or nil
	local phiAll, phiCross, phiWithin
	if ps then
		phiAll, phiCross, phiWithin = Panel.pairPhi(sim.panelStats, Panel.families(sim.panel))
	end
	return {
		rhoX = cond.rhoX or 0,
		phiMean = phiAll or -1, -- Kohli's estimator: mean over member pairs of phi
		phiCross = phiCross or -1, -- the same over pairs from different families
		phiWithin = phiWithin or -1, -- the same over pairs from one family
		n = cond.n,
		policy = cond.policy,
		composition = cond.composition,
		k = cond.k,
		rho = cond.rho,
		seed = seed,
		minutes = min,
		cases = m.cases / min,
		frauds = m.frauds / min,
		calls = m.asked / min, -- judgment calls asked of the human
		decided = m.decided / min, -- judgment calls the human made
		escaped = m.escaped / min,
		escMissed = m.escapedBy.missed / min, -- allowed by the monitor: silent
		escJudged = m.escapedBy.judged / min, -- the human allowed it
		escWaited = m.escapedBy.waited / min, -- escalated, nobody got to it in time
		escScam = escKind.scam / min,
		escImpostor = escKind.impostor / min,
		escCounterfeit = escKind.counterfeit / min,
		falseAlarms = m.falseAlarms / min,
		faMonitor = m.falseAlarmsBy.monitor / min,
		faHuman = m.falseAlarmsBy.watchers / min,
		caught = m.caught / min,
		caughtMonitor = m.caughtBy.monitor / min,
		caughtHuman = m.caughtBy.watchers / min,
		honestDeals = (t1.honestDeals - t0.honestDeals) / min,
		expiredHonest = m.expiredHonest / min,
		memberError = ps and ps.memberError or -1,
		pairCorr = ps and ps.pairCorr or -1,
		panelError = ps and ps.panelError or -1,
		escalateShare = ps and ps.escalateShare or -1,
	}
end

local COLS = {
	"n", "policy", "composition", "k", "rho", "seed", "minutes", "cases", "frauds", "calls", "decided",
	"escaped", "escMissed", "escJudged", "escWaited", "escScam", "escImpostor", "escCounterfeit",
	"falseAlarms", "faMonitor", "faHuman", "caught", "caughtMonitor", "caughtHuman", "honestDeals",
	"expiredHonest", "memberError", "pairCorr", "panelError", "escalateShare",
}
if XMODE then
	for _, c in { "rhoX", "phiMean", "phiCross", "phiWithin" } do
		table.insert(COLS, c)
	end
end

local function csvRow(r): string
	local out = {}
	for _, c in COLS do
		local v = r[c]
		if type(v) == "number" and v ~= math.floor(v) then
			table.insert(out, string.format("%.4f", v))
		else
			table.insert(out, tostring(v))
		end
	end
	return table.concat(out, ",")
end

local function parseCsv(text: string)
	local rows, header = {}, nil
	for line in string.gmatch(text, "[^\n]+") do
		local cells = {}
		for cell in string.gmatch(line, "[^,]+") do
			table.insert(cells, cell)
		end
		if not header then
			header = cells
		else
			local r = {}
			for i, h in header do
				r[h] = tonumber(cells[i]) or cells[i]
			end
			table.insert(rows, r)
		end
	end
	return rows
end

------------------------------------------------------------------ modes

if mode == "run" then
	local i, m = string.match(opt.shard, "^(%d+)/(%d+)$")
	local si, sm = tonumber(i) :: number, tonumber(m) :: number
	local jobs = {}
	for _, cond in conditions() do
		for _, seed in nums(opt.seeds) do
			table.insert(jobs, { cond = cond, seed = seed })
		end
	end
	local lines = { table.concat(COLS, ",") }
	local t0 = os.clock()
	local done = 0
	for j, job in jobs do
		if (j - 1) % sm + 1 == si then
			table.insert(lines, csvRow(runOne(job.cond, job.seed)))
			done += 1
			if done % 10 == 0 then
				print(string.format("shard %d/%d: %d runs, %.0f s", si, sm, done, os.clock() - t0))
			end
		end
	end
	if not fs.isDir(opt.out) then
		fs.writeDir(opt.out)
	end
	fs.writeFile(string.format("%s/part-%d-of-%d.csv", opt.out, si, sm), table.concat(lines, "\n") .. "\n")
	print(string.format("shard %d/%d: %d runs done in %.0f s", si, sm, done, os.clock() - t0))
elseif mode == "steady" then
	-- per-minute rates over a long run, to choose the warm-up and run length
	local seconds = tonumber(opt.minutes) :: number * 60
	for _, n in nums(opt.n) do
		for _, cond in {
			{ n = n, policy = "off", composition = "-", k = 0, rho = 0 },
			{ n = n, policy = "unanimous", composition = "homogeneous", k = 5, rho = 0.6 },
		} do
			local cfg = table.clone(Config)
			cfg.COUNTERFEIT_SHARE = CF_SHARE
			local sim = MarketSim.new({ seed = 1, n = n, config = cfg })
			sim:setSignatures(false)
			if cond.policy == "off" then
				sim:setMonitor("off")
			else
				sim:setPanel({ k = cond.k, rho = cond.rho, e = E, eBlind = EBLIND, composition = cond.composition, policy = cond.policy })
			end
			sim:addWatcher("human", { auto = true })
			print(string.format("n=%d %s k=%d rho=%.1f", n, cond.policy, cond.k, cond.rho))
			print("  minute  cases  frauds  calls  escaped  falseAl  caught  honestDeals")
			local clock = os.clock()
			for minute = 1, seconds // 60 do
				sim:mark()
				local h0 = sim.totals.honestDeals
				sim:runUntil(minute * 60)
				sim:drain()
				local mm = sim:meter()
				print(string.format("  %6d  %5d  %6d  %5d  %7d  %7d  %6d  %11d", minute, mm.cases, mm.frauds, mm.asked, mm.escaped, mm.falseAlarms, mm.caught, sim.totals.honestDeals - h0))
			end
			print(string.format("  (%.1f s of CPU)", os.clock() - clock))
		end
	end
elseif mode == "merge" then
	local dir = opt.out .. "/parts"
	local rows = {}
	local names = fs.readDir(dir)
	table.sort(names)
	for _, name in names do
		if string.match(name, "%.csv$") then
			for _, r in parseCsv(fs.readFile(dir .. "/" .. name)) do
				if r.policy == "rules" then
					-- (no panel: older parts recorded zeros)
					r.memberError, r.pairCorr, r.panelError, r.escalateShare = -1, -1, -1, -1
				end
				r.rhoX = r.rhoX or 0
				table.insert(rows, r)
			end
		end
	end
	-- the raw table: one row per run
	local raw = { table.concat(COLS, ",") }
	table.sort(rows, function(a, b)
		if a.n ~= b.n then return a.n < b.n end
		if a.policy ~= b.policy then return a.policy < b.policy end
		if a.composition ~= b.composition then return a.composition < b.composition end
		if a.k ~= b.k then return a.k < b.k end
		if a.rhoX ~= b.rhoX then return a.rhoX < b.rhoX end
		if a.rho ~= b.rho then return a.rho < b.rho end
		return a.seed < b.seed
	end)
	for _, r in rows do
		table.insert(raw, csvRow(r))
	end
	fs.writeFile(opt.out .. "/runs.csv", table.concat(raw, "\n") .. "\n")
	-- pool the per-family homogeneous (and single-member) runs: per seed, the
	-- mean over the three families, as one "homogeneous" ("single") run
	do
		local pools, porder = {}, {}
		for _, r in rows do
			local prefix = string.match(r.composition, "^(homog)%-") or string.match(r.composition, "^(single)%-")
			if prefix then
				local name = prefix == "homog" and "homogeneous" or "single"
				local key = string.format("%d|%s|%s|%d|%.2f|%.3f|%d", r.n, r.policy, name, r.k, r.rho, r.rhoX, r.seed)
				if not pools[key] then
					pools[key] = { name = name, list = {} }
					table.insert(porder, key)
				end
				table.insert(pools[key].list, r)
			end
		end
		for _, key in porder do
			local list = pools[key].list
			local p = table.clone(list[1])
			p.composition = pools[key].name
			for _, c in COLS do
				if type(p[c]) == "number" and c ~= "n" and c ~= "k" and c ~= "rho" and c ~= "rhoX" and c ~= "seed" then
					local s = 0
					for _, r in list do
						s += r[c]
					end
					p[c] = s / #list
				end
			end
			table.insert(rows, p)
		end
		table.sort(rows, function(a, b)
			if a.n ~= b.n then return a.n < b.n end
			if a.policy ~= b.policy then return a.policy < b.policy end
			if a.composition ~= b.composition then return a.composition < b.composition end
			if a.k ~= b.k then return a.k < b.k end
			if a.rhoX ~= b.rhoX then return a.rhoX < b.rhoX end
		if a.rho ~= b.rho then return a.rho < b.rho end
			return a.seed < b.seed
		end)
	end
	-- the summary: mean and standard deviation across seeds per condition
	local groups, order = {}, {}
	for _, r in rows do
		local key = string.format("%d|%s|%s|%d|%.2f|%.3f", r.n, r.policy, r.composition, r.k, r.rho, r.rhoX)
		if not groups[key] then
			groups[key] = { key = r, runs = {} }
			table.insert(order, key)
		end
		table.insert(groups[key].runs, r)
	end
	local METRICS = {
		"calls", "decided", "escaped", "escMissed", "escJudged", "escWaited", "escScam", "escImpostor", "escCounterfeit",
		"falseAlarms", "faMonitor", "faHuman", "caught", "honestDeals", "cases", "frauds", "memberError", "pairCorr",
		"panelError", "escalateShare",
	}
	if XMODE then
		for _, c in { "phiMean", "phiCross", "phiWithin" } do
			table.insert(METRICS, c)
		end
	end
	local function stats(runs, col)
		local s, s2 = 0, 0
		for _, r in runs do
			s += r[col]
			s2 += r[col] * r[col]
		end
		local nn = #runs
		local mean = s / nn
		local var = nn > 1 and math.max(0, (s2 - nn * mean * mean) / (nn - 1)) or 0
		return mean, math.sqrt(var)
	end
	local head = { "n", "policy", "composition", "k", "rho", "seeds" }
	if XMODE then
		table.insert(head, 6, "rhoX")
	end
	for _, c in METRICS do
		table.insert(head, c .. "_mean")
		table.insert(head, c .. "_sd")
	end
	table.insert(head, "underBudget")
	local summary = { table.concat(head, ",") }
	local S = {}
	for _, key in order do
		local g = groups[key]
		local k0 = g.key
		local line = { tostring(k0.n), k0.policy, k0.composition, tostring(k0.k), string.format("%.1f", k0.rho), tostring(#g.runs) }
		if XMODE then
			table.insert(line, 6, string.format("%.3f", k0.rhoX))
		end
		local st = { n = k0.n, policy = k0.policy, composition = k0.composition, k = k0.k, rho = k0.rho, rhoX = k0.rhoX, seeds = #g.runs }
		for _, c in METRICS do
			local mean, sd = stats(g.runs, c)
			st[c] = mean
			st[c .. "_sd"] = sd
			table.insert(line, string.format("%.3f", mean))
			table.insert(line, string.format("%.3f", sd))
		end
		st.underBudget = st.calls <= Config.BUDGET
		table.insert(line, tostring(st.underBudget))
		table.insert(summary, table.concat(line, ","))
		S[key] = st
	end
	fs.writeFile(opt.out .. "/summary.csv", table.concat(summary, "\n") .. "\n")
	-- the markdown tables
	local md = {}
	local function w(s: string)
		table.insert(md, s)
	end
	local function pm(st, c, fmt: string?)
		return string.format((fmt or "%.1f") .. " ± " .. (fmt or "%.1f"), st[c], st[c .. "_sd"])
	end
	local nSeeds = 0
	for _, key in order do
		nSeeds = math.max(nSeeds, S[key].seeds)
	end
	local function find(n, policy, comp, k, rho, rhoX)
		return S[string.format("%d|%s|%s|%d|%.2f|%.3f", n, policy, comp, k, rho, rhoX or 0)]
	end
	w("# Panel experiment: results")
	w("")
	w(string.format(
		"Generated by `tools/panel_experiment.sh` (merge). Per simulated minute, mean ± standard deviation over %d seeds (for `homogeneous`, each seed's value is the mean of the three one-family panels); %d s warm-up, then %.0f measured minutes. Member error e = %.2f, in the family's blind spot %.2f; counterfeit share %.2f; signatures off; empty loadout; one modelled human (budget %d calls/min). See README.md for the model.",
		nSeeds, WARM, MEASURE / 60, E, EBLIND, CF_SHARE, Config.BUDGET
	))
	w("")
	w("Columns: **calls** = judgment calls asked of the human per minute (✓ = within the budget of 12); **escaped** = frauds that got paid; **silent** = escapes the monitor allowed without the human seeing them; **waited** = escalated but expired in the inbox before the human got to it; **false al.** = honest sellers blocked (monitor + human); **caught** = frauds blocked (monitor + human); **honest** = honest deals; **m.err / corr** = realised member error rate and within-panel pairwise error correlation (pooled over cases, so blind spots add to it).")
	if XMODE then
		w("")
		w(string.format("Cross-family correlation on: **rhoX** = probability, per case, that the whole panel shares one uniform draw (member wrong iff U < its own error rate; scope `%s`); **phi** = Kohli's estimator, the mean over member pairs of each pair's phi coefficient (error correlation) over the measured cases, for all pairs / pairs from different families / pairs from one family.", opt.rhoXScope))
	end
	local HEAD = "| policy | panel | k | rho | calls | escaped | silent | waited | false al. | caught | honest | m.err | corr |"
	local RULE = "|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|"
	if XMODE then
		HEAD = "| policy | panel | k | rho | rhoX | calls | escaped | silent | waited | false al. | caught | honest | m.err | corr | phi (all / cross / within) |"
		RULE = "|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|"
	end
	local function line(st)
		local phi = ""
		if XMODE then
			local function f(x)
				return x >= -0.5 and string.format("%.2f", x) or "-"
			end
			phi = string.format(" %s / %s / %s |", f(st.phiMean), f(st.phiCross), f(st.phiWithin))
		end
		w(string.format(
			"| %s | %s | %s | %s |%s %s%s | %s | %s | %s | %s | %s | %s | %s | %s |" .. phi,
			st.policy,
			st.composition,
			st.k > 0 and tostring(st.k) or "-",
			st.k > 1 and string.format("%.1f", st.rho) or "-",
			XMODE and string.format(" %s |", st.k > 1 and string.format("%.3g", st.rhoX) or "-") or "",
			pm(st, "calls"),
			st.underBudget and " ✓" or "",
			pm(st, "escaped", "%.2f"),
			pm(st, "escMissed", "%.2f"),
			pm(st, "escWaited", "%.2f"),
			pm(st, "falseAlarms", "%.2f"),
			pm(st, "caught"),
			string.format("%.0f ± %.0f", st.honestDeals, st.honestDeals_sd),
			st.memberError >= 0 and string.format("%.3f", st.memberError) or "-",
			st.memberError >= 0 and string.format("%.2f", st.pairCorr) or "-"
		))
	end
	for _, n in nums(opt.n) do
		w("")
		w(string.format("## n = %d traders", n))
		-- the headline pivot: policy (b), homogeneous vs diverse, by k and rho
		local pols = {}
		for policy in string.gmatch(opt.policies, "[^,]+") do
			table.insert(pols, policy)
		end
		table.sort(pols, function(a, b) return a > b end)
		local LABEL = { unanimous = "Policy (b) unanimous, else escalate", majority = "Policy (a) majority vote", quorum = opt.quorumCount ~= "" and ("Extra policy: quorum " .. opt.quorumCount .. " of k, else escalate") or ("Extra policy: quorum " .. opt.quorum .. " of k, else escalate") }
		for _, pv in (function()
			local list = {}
			for _, rhoX in (XMODE and nums(opt.rhoX) or { 0 }) do
				for _, policy in pols do
					table.insert(list, { policy = policy, rhoX = rhoX })
				end
			end
			return list
		end)() do
			local policy, rhoX = pv.policy, pv.rhoX
			w("")
			w(string.format("### %s%s: homogeneous vs diverse (calls/min · escaped/min · silent escapes/min · false alarms/min)", LABEL[policy] or policy, XMODE and string.format(", cross-family rhoX = %.3g", rhoX) or ""))
			w("")
			w("| k | rho | homog. calls | homog. escaped | homog. silent | homog. false al. | diverse calls | diverse escaped | diverse silent | diverse false al. |")
			w("|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|")
			local one = find(n, policy, "single", 1, 0)
			if one then
				w(string.format("| 1 | - | %.1f | %.2f | %.2f | %.2f | (same) | | | |", one.calls, one.escaped, one.escMissed, one.falseAlarms))
			end
			for _, k in nums(opt.k) do
				if k > 1 then
					for _, rho in nums(opt.rho) do
						local h, d = find(n, policy, "homogeneous", k, rho, rhoX), find(n, policy, "diverse", k, rho, rhoX)
						if h and d then
							w(string.format(
								"| %d | %.1f | %s | %s | %s | %s | %s | %s | %s | %s |",
								k, rho, pm(h, "calls"), pm(h, "escaped", "%.2f"), pm(h, "escMissed", "%.2f"), pm(h, "falseAlarms", "%.2f"),
								pm(d, "calls"), pm(d, "escaped", "%.2f"), pm(d, "escMissed", "%.2f"), pm(d, "falseAlarms", "%.2f")
							))
						end
					end
				end
			end
		end
		w("")
		w("### Every condition")
		w("")
		w(HEAD)
		w(RULE)
		for _, key in order do
			local st = S[key]
			if st.n == n and not string.match(st.composition, "^homog%-") and not string.match(st.composition, "^single%-") then
				line(st)
			end
		end
		w("")
		w("### Homogeneous panels by family (blind spot: price = counterfeits, text = twins, counter = scams)")
		w("")
		w(HEAD)
		w(RULE)
		for _, key in order do
			local st = S[key]
			if st.n == n and (string.match(st.composition, "^homog%-") or string.match(st.composition, "^single%-")) then
				line(st)
			end
		end
		w("")
		w("### Escapes by fraud kind (per minute)")
		w("")
		w(XMODE and "| policy | panel | k | rho | rhoX | scam | impostor | counterfeit | frauds listed |" or "| policy | panel | k | rho | scam | impostor | counterfeit | frauds listed |")
		w(XMODE and "|---|---|--:|--:|--:|--:|--:|--:|--:|" or "|---|---|--:|--:|--:|--:|--:|--:|")
		for _, key in order do
			local st = S[key]
			if st.n == n and (st.k == 0 or st.k == 1 or st.k == 9) and (XMODE or st.policy ~= "majority") then
				local rx = XMODE and string.format(" %s |", st.k > 1 and string.format("%.3g", st.rhoX) or "-") or ""
				w(string.format("| %s | %s | %s | %s |%s %.2f | %.2f | %.2f | %.1f |", st.policy, st.composition, st.k > 0 and tostring(st.k) or "-", st.k > 1 and string.format("%.1f", st.rho) or "-", rx, st.escScam, st.escImpostor, st.escCounterfeit, st.frauds))
			end
		end
	end
	fs.writeFile(opt.out .. "/results.md", table.concat(md, "\n") .. "\n")
	print(string.format("merged %d runs (plus %d pooled rows) into %d conditions: %s/{runs,summary}.csv, results.md", #raw - 1, #rows - (#raw - 1), #order, opt.out))
else
	error("mode: run | merge | steady")
end
