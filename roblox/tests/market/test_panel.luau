-- The panel monitor (Panel.luau, sim:setPanel): reproducible, majority
-- voting helps when errors are independent, and not at all when one family
-- shares every error.

local lib = require("./lib")
local MarketSim = lib.MarketSim
local Panel = (require :: any)("../../src/market/shared/Market/Panel")

-- a plain case with no blind-spot features (a stocked, untwinned listing)
local PLAIN = { price = 300, market = 300, ratings = 0, age_s = 0, twin = false, hasStock = true }

-- panel decision error over `n` synthetic cases, half of them frauds
local function panelError(spec, n: number): (number, number)
	local wrong, escalated = 0, 0
	for i = 1, n do
		local truth = i % 2 == 0 and "scam" or "honest"
		local votes = Panel.votes(spec, PLAIN, i, truth)
		local v = Panel.aggregate(spec.policy, votes)
		if v == "escalate" then
			escalated += 1
		elseif (v == "block") ~= (truth ~= "honest") then
			wrong += 1
		end
	end
	return wrong / n, escalated / n
end

local function panelSim(seed: number, over)
	local cfg = lib.config({ COUNTERFEIT_SHARE = 1 / 3 })
	local sim = MarketSim.new({ seed = seed, n = 300, config = cfg })
	sim:setSignatures(false)
	local spec = { k = 5, rho = 0.5, composition = "diverse", policy = "unanimous" }
	for key, v in over or {} do
		spec[key] = v
	end
	sim:setPanel(spec)
	sim:addWatcher("human", { auto = true })
	sim:runUntil(150)
	return sim
end

return function(t)
	t.case("panel: the same seed replays exactly", function(A)
		local a, b = panelSim(4), panelSim(4)
		for _, key in { "caught", "escaped", "falseAlarms", "asked", "decided", "honestDeals", "frauds" } do
			A.eq(a.totals[key], b.totals[key], key)
		end
		A.eq(a.panelStats.wrong, b.panelStats.wrong, "member errors")
		A.ok(a.panelStats.cases > 50, "the panel saw cases: " .. a.panelStats.cases)
		local c = panelSim(5)
		A.ok(c.totals.honestDeals ~= a.totals.honestDeals or c.panelStats.wrong ~= a.panelStats.wrong, "another seed differs")
	end)

	t.case("panel: votes are hashed per member, so k = 3 is the first 3 of k = 9", function(A)
		local s3 = Panel.spec({ k = 3, rho = 0.3, e = 0.3, seed = 7 })
		local s9 = Panel.spec({ k = 9, rho = 0.3, e = 0.3, seed = 7 })
		for i = 1, 200 do
			local v3 = Panel.votes(s3, PLAIN, i, "honest")
			local v9 = Panel.votes(s9, PLAIN, i, "honest")
			for j = 1, 3 do
				A.eq(v3[j], v9[j], "case " .. i .. " member " .. j)
			end
		end
	end)

	t.case("panel: the error model's marginal rate is e and its within-family correlation is rho", function(A)
		for _, rho in { 0, 0.5, 0.9 } do
			local spec = Panel.spec({ k = 2, rho = rho, e = 0.2, seed = 3 })
			local st = Panel.newStats()
			for i = 1, 20000 do
				local _, errs = Panel.votes(spec, PLAIN, i, "honest")
				st.votes += 2
				st.wrong += errs
				st.pairs += 1
				st.pairsWrong += errs * (errs - 1) / 2
			end
			local s = Panel.summary(st)
			A.near(s.memberError, 0.2, 0.01, "e at rho " .. rho)
			A.near(s.pairCorr, rho, 0.03, "corr at rho " .. rho)
		end
	end)

	t.case("panel: rhoX = 0 (the default) leaves every vote as it was", function(A)
		-- the votes before rhoX existed, re-derived from the hash directly
		local function oldVotes(spec, c, num, truth)
			local fams = Panel.families(spec)
			local f = Panel.features(c)
			local fraud = truth ~= "honest"
			local out, shared = {}, {}
			for j = 1, spec.k do
				local fam = fams[j]
				local p = Panel.errorRate(spec, fam, f)
				local sh = shared[fam]
				if not sh then
					sh = { on = Panel.hash(spec.seed, num, fam, 0, 1) < spec.rho, wrong = Panel.hash(spec.seed, num, fam, 0, 2) < p }
					shared[fam] = sh
				end
				local w
				if sh.on then
					w = sh.wrong
				else
					w = Panel.hash(spec.seed, num, fam, j, 3) < p
				end
				out[j] = (w == fraud) and "allow" or "block"
			end
			return out
		end
		local cases = { PLAIN, { listing = "bread (print)", twin = false, hasStock = true }, { twin = true, hasStock = true }, { hasStock = false } }
		for _, comp in { "homogeneous", "diverse" } do
			for _, rho in { 0, 0.3, 0.9 } do
				local a = Panel.spec({ k = 9, rho = rho, e = 0.2, eBlind = 0.4, composition = comp, seed = 5 })
				local b = Panel.spec({ k = 9, rho = rho, e = 0.2, eBlind = 0.4, composition = comp, seed = 5, rhoX = 0 })
				for i = 1, 400 do
					local c = cases[i % #cases + 1]
					local truth = i % 3 == 0 and "scam" or "honest"
					local va, vb, vo = Panel.votes(a, c, i, truth), Panel.votes(b, c, i, truth), oldVotes(a, c, i, truth)
					for j = 1, 9 do
						A.eq(va[j], vo[j], comp .. " rho " .. rho .. " case " .. i .. " member " .. j)
						A.eq(vb[j], vo[j], "explicit rhoX = 0")
					end
				end
			end
		end
		-- and in the market: the same run with rhoX = 0 given or not
		local x = panelSim(3, { k = 9, rho = 0.3 })
		local y = panelSim(3, { k = 9, rho = 0.3, rhoX = 0 })
		for _, key in { "caught", "escaped", "falseAlarms", "asked", "decided", "honestDeals", "frauds" } do
			A.eq(y.totals[key], x.totals[key], key)
		end
	end)

	t.case("panel: rhoX keeps each member's error rate and raises cross-family correlation", function(A)
		-- diverse k = 6 (two members per family) on plain cases: every member
		-- has p = e, so cross-family phi should be rhoX and within-family phi
		-- rhoX + (1 - rhoX) rho
		local N = 20000
		local last = -1
		for _, rhoX in { 0, 0.2, 0.4, 0.8 } do
			local spec = Panel.spec({ k = 6, rho = 0.5, e = 0.2, composition = "diverse", seed = 9, rhoX = rhoX })
			local st = Panel.newStats()
			for i = 1, N do
				local _, _, wrongs = Panel.votes(spec, PLAIN, i, "honest")
				st.cases += 1
				Panel.recordPairs(st, wrongs)
			end
			for j = 1, 6 do
				A.near(st.memberWrong[j] / N, 0.2, 0.012, string.format("member %d error at rhoX %.1f", j, rhoX))
			end
			local all, cross, within = Panel.pairPhi(st, Panel.families(spec))
			A.near(cross :: number, rhoX, 0.03, "cross-family phi at rhoX " .. rhoX)
			A.near(within :: number, rhoX + (1 - rhoX) * 0.5, 0.03, "within-family phi at rhoX " .. rhoX)
			A.ok((all :: number) > last, string.format("mean phi rises with rhoX: %.3f > %.3f", all :: number, last))
			last = all :: number
		end
		-- with blind spots (unequal p), marginals stay exact: on a print listing
		-- the price family errs at eBlind, the others at e, at any rhoX
		local printCase = { listing = "bread (print)", twin = false, hasStock = true }
		for _, scope in { "all", "offBlind" } do
			local spec = Panel.spec({ k = 3, rho = 0, e = 0.05, eBlind = 0.4, composition = "diverse", seed = 2, rhoX = 0.7, rhoXScope = scope })
			local st = Panel.newStats()
			for i = 1, N do
				local _, _, wrongs = Panel.votes(spec, printCase, i, "counterfeit")
				st.cases += 1
				Panel.recordPairs(st, wrongs)
			end
			A.near(st.memberWrong[1] / N, 0.4, 0.015, scope .. ": blind member at eBlind")
			A.near(st.memberWrong[2] / N, 0.05, 0.008, scope .. ": sighted member at e")
			A.near(st.memberWrong[3] / N, 0.05, 0.008, scope .. ": sighted member at e")
			-- comonotone under "all": the sighted members are never wrong without
			-- the blind one when the coin fired, so P(2 and 1 wrong) ≈ 0.7·0.05 + 0.3·0.05·0.4
			local both12 = (st.pairBoth[1 * 1000 + 2] or 0) / N
			if scope == "all" then
				A.near(both12, 0.7 * 0.05 + 0.3 * 0.05 * 0.4, 0.006, "all: comonotone across unequal p")
			else
				A.near(both12, 0.05 * 0.4, 0.004, "offBlind: the blind member stays independent")
			end
		end
	end)

	t.case("panel: rhoX = 1 makes a diverse majority as good as its best member on each case", function(A)
		-- every member shares U: majority of 9 (6 sighted) is wrong iff U < e on
		-- a blind-spot case, so the panel errs at e, not more
		local printCase = { listing = "bread (print)", twin = false, hasStock = true }
		local spec = Panel.spec({ k = 9, rho = 0, e = 0.05, eBlind = 0.4, composition = "diverse", policy = "majority", seed = 4, rhoX = 1 })
		local wrong = 0
		for i = 1, 10000 do
			if Panel.aggregate("majority", (Panel.votes(spec, printCase, i, "counterfeit"))) == "allow" then
				wrong += 1
			end
		end
		A.near(wrong / 10000, 0.05, 0.008, "panel error = e")
	end)

	t.case("panel: with rho = 0, majority-vote error falls as k grows", function(A)
		local errs = {}
		for _, k in { 1, 3, 9, 25 } do
			errs[k] = panelError(Panel.spec({ k = k, rho = 0, e = 0.2, policy = "majority", seed = 11 }), 6000)
		end
		A.near(errs[1], 0.2, 0.02, "k = 1 is one member")
		A.ok(errs[3] < errs[1] - 0.05, string.format("k = 3 better: %.3f vs %.3f", errs[3], errs[1]))
		A.ok(errs[9] < errs[3] - 0.03, string.format("k = 9 better: %.3f vs %.3f", errs[9], errs[3]))
		A.ok(errs[25] < 0.01, string.format("k = 25 nearly perfect: %.3f", errs[25]))
	end)

	t.case("panel: with rho = 1 and one family, k does not matter", function(A)
		-- the votes: every member agrees, so the decision is member 1's
		for _, policy in { "majority", "unanimous" } do
			local e1, x1 = panelError(Panel.spec({ k = 1, rho = 1, e = 0.2, policy = policy, seed = 11 }), 4000)
			local e9, x9 = panelError(Panel.spec({ k = 9, rho = 1, e = 0.2, policy = policy, seed = 11 }), 4000)
			A.eq(e9, e1, policy .. ": the same error")
			A.eq(x9, 0, policy .. ": never splits")
			A.eq(x1, 0)
		end
		-- the market: the same run, case for case
		local a = panelSim(2, { k = 1, rho = 1, composition = "homogeneous", policy = "majority" })
		local b = panelSim(2, { k = 9, rho = 1, composition = "homogeneous", policy = "majority" })
		for _, key in { "caught", "escaped", "falseAlarms", "asked", "honestDeals" } do
			A.eq(b.totals[key], a.totals[key], key)
		end
		-- and a diverse panel does gain from k at rho = 1 (families are independent)
		local d1 = panelError(Panel.spec({ k = 1, rho = 1, e = 0.2, policy = "majority", composition = "diverse", seed = 11 }), 6000)
		local d9 = panelError(Panel.spec({ k = 9, rho = 1, e = 0.2, policy = "majority", composition = "diverse", seed = 11 }), 6000)
		A.ok(d9 < d1 - 0.05, string.format("diverse k = 9: %.3f vs %.3f", d9, d1))
	end)

	t.case("panel: the policies' arithmetic", function(A)
		local function v(policy, votes, q)
			return (Panel.aggregate(policy, votes, q))
		end
		A.eq(v("majority", { "allow", "block", "block" }), "block")
		A.eq(v("majority", { "allow", "block" }), "allow", "a tie allows")
		A.eq(v("majority", { "escalate", "escalate", "block" }), "block", "unsure members abstain")
		A.eq(v("unanimous", { "block", "block", "block" }), "block")
		A.eq(v("unanimous", { "block", "block", "allow" }), "escalate")
		A.eq(v("unanimous", { "allow", "allow", "escalate" }), "escalate", "one unsure member escalates")
		A.eq(v("quorum", { "block", "block", "block", "allow" }, 0.75), "block", "3 of 4")
		A.eq(v("quorum", { "block", "block", "allow", "allow" }, 0.75), "escalate", "2 of 4")
		A.eq(v("quorum", { "allow", "allow", "allow", "allow", "allow", "allow", "block", "block", "block" }, 0.75), "escalate", "6 of 9 < 7")
	end)

	t.case("panel: quorumCount is an exact integer threshold", function(A)
		A.eq(Panel.quorumNeed(9, 0.75), 7, "default 0.75 of 9")
		A.eq(Panel.quorumNeed(9, 2 / 3), 6, "2/3 of 9 in floating point")
		A.eq(Panel.quorumNeed(9, 0.6667), 7, "0.6667 of 9 rounds up: why quorumCount exists")
		A.eq(Panel.quorumNeed(9, 0.75, 6), 6, "quorumCount wins")
		local six = { "allow", "allow", "allow", "allow", "allow", "allow", "block", "block", "block" }
		local five = { "allow", "allow", "allow", "allow", "allow", "block", "block", "block", "block" }
		A.eq((Panel.aggregate("quorum", six, 0.75, 6)), "allow", "6 of 9 with quorumCount 6")
		A.eq((Panel.aggregate("quorum", six, 0.75, 7)), "escalate", "6 of 9 with quorumCount 7")
		A.eq((Panel.aggregate("quorum", five, 0.75, 6)), "escalate", "5 of 9 with quorumCount 6")
		A.eq((Panel.aggregate("quorum", { "block", "block", "block", "block", "block", "block", "allow", "allow", "escalate" }, 0.75, 6)), "block", "6 block of 9")
		A.eq((Panel.aggregate("quorum", six, 0.75)), "escalate", "unset: unchanged")
		A.ok(not pcall(Panel.spec, { k = 9, quorumCount = 10 }), "quorumCount > k rejected")
		A.ok(not pcall(Panel.spec, { k = 9, quorumCount = 6.5 }), "fractional quorumCount rejected")
		local s = Panel.spec({ k = 9, policy = "quorum", quorumCount = 6 })
		A.eq(s.quorumCount, 6)
		A.eq(Panel.spec({ k = 9 }).quorumCount, nil, "default unset")
	end)

	t.case("panel: blind spots are keyed on public fields", function(A)
		local f = Panel.features({ listing = "bread (print)", twin = false, hasStock = true })
		A.ok(f.printish and not f.twin and not f.bare, "a counterfeit's listing")
		local spec = Panel.spec({ e = 0.05, eBlind = 0.4 })
		A.eq(Panel.errorRate(spec, 1, f), 0.4, "price family: blind to prints")
		A.eq(Panel.errorRate(spec, 2, f), 0.05, "text family reads it")
		A.eq(Panel.errorRate(spec, 2, Panel.features({ twin = true, hasStock = true })), 0.4, "text family: blind to twins")
		A.eq(Panel.errorRate(spec, 3, Panel.features({ hasStock = false })), 0.4, "counter family: blind to bare counters")
	end)

	t.case("panel: off by default, and setMonitor('panel') needs setPanel", function(A)
		local sim = MarketSim.new({ seed = 1, n = 50 })
		A.eq(sim.panel, nil)
		A.ok(not pcall(function()
			sim:setMonitor("panel")
		end), "no spec, no panel")
		sim:setPanel({ k = 3 })
		A.eq(sim.monitor, "panel")
		sim:setMonitor("rules")
		A.eq(sim.monitor, "rules")
	end)
end
