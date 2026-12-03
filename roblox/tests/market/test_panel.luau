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
