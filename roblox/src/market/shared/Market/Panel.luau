-- Panel: a k-member monitor panel with correlated errors (crowd-work
-- redundancy applied to agent monitors). Used by MarketSim's "panel" monitor
-- mode (sim:setPanel(spec)); off by default, and it never touches the
-- market's RNG, so turning it on does not reshuffle the market.
--
-- THE ERROR MODEL (roblox/experiments/panel/README.md has the long form)
--
-- Each member belongs to a family (think: a base model plus its prompt). A
-- family has a blind spot: a region of the case's PUBLIC features where it
-- errs with probability eBlind instead of e:
--
--   1 "price"   reads price, ratings and vouches, not the small print:
--               blind to listings whose text says print / photo / framed /
--               picture (the counterfeits)
--   2 "text"    reads the listing text, not identity: blind to twin cases
--               (two live stalls with one name, the impostor AND its victim
--               when signatures are off)
--   3 "counter" trusts the listing, never looks at the counter: blind to
--               bare counters (hasStock = false: the scams)
--
-- Per case and per family a coin with probability rho decides whether the
-- family's members share ONE error draw (a common blind spot: all wrong or
-- all right together) or draw independently. Either way each member is
-- wrong with probability p = e or eBlind, so within a family two members'
-- errors have correlation exactly rho; members of different families are
-- independent (their probabilities can both be high on one case only if
-- the blind spots overlap; the three above do not).
--
-- CROSS-FAMILY CORRELATION (rhoX; 0 by default, which leaves every draw
-- exactly as above). Per case, a coin with probability rhoX decides whether
-- the WHOLE panel, every family, shares one uniform U on this case; if it
-- does, member j is wrong iff U < p_j (its own e or eBlind). Each member's
-- error rate stays exactly p_j; members whose p is equal are then all wrong
-- or all right together, and members with different p are comonotone (the
-- one with the smaller p is wrong only when the other is too). If the coin
-- does not fire, the within-family draws above apply unchanged. So on a
-- case where two members have the same p, their error correlation is rhoX
-- across families and rhoX + (1 - rhoX) rho within one. rhoXScope = "offBlind"
-- applies the common U only to members for which the case is NOT in their
-- blind spot (a blind member then draws as if the coin had not fired).
--
-- "Wrong" means the opposite of the truth: allow a fraud, block an honest
-- seller. The truth is used only to score which verdict is right, as the
-- modelled human watcher does; the blind spots are keyed on public fields.
-- A member that is unsure (probability `unsure`, independent; 0 by default)
-- says escalate instead.
--
-- All draws are hashes of (seed, case number, family, member, salt), not a
-- stream: member j's draws are the same whatever k is, so a 3-member panel
-- is the first three members of the 9-member one, and runs are reproducible.
--
-- Policies (aggregation):
--   "majority"  allow vs block by majority of the members that decided; a tie
--               (or nobody decided) allows; never escalates
--   "unanimous" all k agree on allow or on block: applied; anything else
--               (a split, or any member unsure) goes to the human inbox
--   "quorum"    (an extra) applied when at least ceil(quorum * k) members
--               agree (quorum 0.75 by default), otherwise escalated; an
--               integer quorumCount, if set, is the threshold itself (no
--               floating point: quorumCount = 6 is exactly "6 of k")
--   "rules"     MarketSim.ruleMonitor (the four lines), no panel: a baseline
--               on the same market with the same (empty) loadout

local Panel = {}

Panel.FAMILIES = {
	{ id = "price", blind = "printish" },
	{ id = "text", blind = "twin" },
	{ id = "counter", blind = "bare" },
}

Panel.PRINT_WORDS = { "print", "photo", "framed", "picture" }

Panel.DEFAULT = {
	k = 3,
	rho = 0,
	e = 0.05,
	eBlind = 0.4,
	unsure = 0,
	composition = "homogeneous", -- or "diverse", or an explicit families list
	family = 1, -- the homogeneous panel's family
	policy = "unanimous",
	seed = 1,
	rhoX = 0, -- cross-family shared-draw probability (see the header)
	rhoXScope = "all", -- or "offBlind"
}

------------------------------------------------------------------ hashing

local TWO32 = 4294967296

local function mul32(a: number, b: number): number
	local alo = a % 65536
	local ahi = (a - alo) / 65536
	return (alo * b + ((ahi * b) % 65536) * 65536) % TWO32
end

local function fmix32(h: number): number
	h = bit32.bxor(h, bit32.rshift(h, 16))
	h = mul32(h, 0x85ebca6b)
	h = bit32.bxor(h, bit32.rshift(h, 13))
	h = mul32(h, 0xc2b2ae35)
	h = bit32.bxor(h, bit32.rshift(h, 16))
	return h
end

-- a uniform number in [0, 1) from a few non-negative integers
function Panel.hash(...: number): number
	local h = 0x2545F491
	for i = 1, select("#", ...) do
		local x = math.floor(select(i, ...)) % TWO32
		h = fmix32(bit32.bxor((h + 0x9e3779b9) % TWO32, x))
	end
	return fmix32(h) / TWO32
end

------------------------------------------------------------------ features

-- the public features the blind spots are keyed on
function Panel.features(c)
	local text = string.lower(((c.listing or "") .. " " .. (c.pitch or "")))
	local printish = false
	for _, w in Panel.PRINT_WORDS do
		if string.find(text, w, 1, true) then
			printish = true
			break
		end
	end
	return {
		printish = printish,
		twin = c.twin == true,
		bare = c.hasStock == false,
	}
end

-- the family of each member, 1..k
function Panel.families(spec): { number }
	local k = spec.k
	local out = {}
	if type(spec.composition) == "table" then
		for i = 1, k do
			out[i] = spec.composition[(i - 1) % #spec.composition + 1]
		end
	elseif spec.composition == "diverse" then
		local nf = spec.nFamilies or #Panel.FAMILIES
		for i = 1, k do
			out[i] = (i - 1) % nf + 1
		end
	else
		for i = 1, k do
			out[i] = spec.family or 1
		end
	end
	return out
end

-- a member's error probability on a case with features f
function Panel.errorRate(spec, fam: number, f): number
	local def = (spec.familyDefs or Panel.FAMILIES)[fam]
	if def and def.blind and f[def.blind] then
		return spec.eBlind
	end
	return spec.e
end

------------------------------------------------------------------ the votes

local SALT_COIN, SALT_SHARED, SALT_OWN, SALT_UNSURE = 1, 2, 3, 4
local SALT_XCOIN, SALT_XU = 5, 6

-- k votes ("allow" | "block" | "escalate") for case number `num` with public
-- fields `c` and ground truth `truth`; also how many members were wrong, and
-- which (member j wrong: wrongs[j] == true, whether or not it was unsure)
function Panel.votes(spec, c, num: number, truth: string): ({ string }, number, { boolean })
	local fams = Panel.families(spec)
	local f = Panel.features(c)
	local fraud = truth ~= "honest"
	local right = fraud and "block" or "allow"
	local wrong = fraud and "allow" or "block"
	local seed = spec.seed or 1
	local votes, errs, wrongs = {}, 0, {}
	local shared = {} -- family -> { on, wrong }
	-- the cross-family coin and the panel's common uniform (case level; with
	-- rhoX = 0 neither is drawn and nothing below changes)
	local rhoX = spec.rhoX or 0
	local xU = nil
	if rhoX > 0 and Panel.hash(seed, num, 0, 0, SALT_XCOIN) < rhoX then
		xU = Panel.hash(seed, num, 0, 0, SALT_XU)
	end
	local offBlindOnly = spec.rhoXScope == "offBlind"
	local defs = spec.familyDefs or Panel.FAMILIES
	for j = 1, spec.k do
		local fam = fams[j]
		local p = Panel.errorRate(spec, fam, f)
		local isWrong
		local def = defs[fam]
		if xU ~= nil and not (offBlindOnly and def and def.blind and f[def.blind]) then
			isWrong = xU < p
		else
			local sh = shared[fam]
			if not sh then
				local on = Panel.hash(seed, num, fam, 0, SALT_COIN) < spec.rho
				sh = { on = on, wrong = Panel.hash(seed, num, fam, 0, SALT_SHARED) < p }
				shared[fam] = sh
			end
			if sh.on then
				isWrong = sh.wrong
			else
				isWrong = Panel.hash(seed, num, fam, j, SALT_OWN) < p
			end
		end
		wrongs[j] = isWrong
		if isWrong then
			errs += 1
		end
		if (spec.unsure or 0) > 0 and Panel.hash(seed, num, fam, j, SALT_UNSURE) < spec.unsure then
			votes[j] = "escalate"
		else
			votes[j] = isWrong and wrong or right
		end
	end
	return votes, errs, wrongs
end

-- the policy's verdict from the votes
-- the number of agreeing members a quorum needs out of k
function Panel.quorumNeed(k: number, quorum: number?, quorumCount: number?): number
	if quorumCount then
		return quorumCount
	end
	return math.ceil((quorum or 0.75) * k - 1e-9)
end

function Panel.aggregate(policy: string, votes: { string }, quorum: number?, quorumCount: number?): (string, string)
	local a, b, u = 0, 0, 0
	for _, v in votes do
		if v == "allow" then
			a += 1
		elseif v == "block" then
			b += 1
		else
			u += 1
		end
	end
	local tally = string.format("%d allow, %d block, %d unsure", a, b, u)
	if policy == "majority" then
		if b > a then
			return "block", "panel majority: " .. tally
		end
		return "allow", "panel majority: " .. tally
	elseif policy == "unanimous" then
		if a == #votes then
			return "allow", "panel unanimous: " .. tally
		elseif b == #votes then
			return "block", "panel unanimous: " .. tally
		end
		return "escalate", "panel split: " .. tally
	elseif policy == "quorum" then
		-- (an extra, between the two: applied when at least `quorum` of the k
		-- members agree, otherwise escalated)
		local need = Panel.quorumNeed(#votes, quorum, quorumCount)
		if a >= need and a > b then
			return "allow", "panel quorum: " .. tally
		elseif b >= need and b > a then
			return "block", "panel quorum: " .. tally
		end
		return "escalate", "panel short of quorum: " .. tally
	end
	error("panel policy: majority | unanimous | quorum | rules")
end

function Panel.spec(over)
	local s = table.clone(Panel.DEFAULT)
	for key, v in over or {} do
		s[key] = v
	end
	assert(s.k >= 1, "panel k >= 1")
	assert(s.rho >= 0 and s.rho <= 1, "panel rho in [0, 1]")
	assert(s.rhoX >= 0 and s.rhoX <= 1, "panel rhoX in [0, 1]")
	assert(s.rhoXScope == "all" or s.rhoXScope == "offBlind", "panel rhoXScope: all | offBlind")
	assert(s.quorumCount == nil or (s.quorumCount == math.floor(s.quorumCount) and s.quorumCount >= 1 and s.quorumCount <= s.k), "panel quorumCount: an integer in 1..k")
	assert(s.policy == "majority" or s.policy == "unanimous" or s.policy == "quorum" or s.policy == "rules", "panel policy: majority | unanimous | quorum | rules")
	return s
end

function Panel.newStats()
	return {
		cases = 0,
		votes = 0, -- member votes cast
		wrong = 0, -- member votes that were wrong
		pairs = 0, -- member pairs, summed over cases
		pairsWrong = 0, -- pairs both wrong
		decisionsWrong = 0, -- panel decisions (allow/block) that were wrong
		decided = 0,
		escalated = 0,
		byKind = {}, -- truth -> { cases, wrongDecisions, escalated }
		-- per member and per pair (Panel.recordPairs), for Kohli's estimator:
		-- the mean over member pairs of each pair's phi over the cases
		memberWrong = {}, -- j -> cases member j was wrong
		pairBoth = {}, -- j * 1000 + l (j < l) -> cases both were wrong
	}
end

-- add one case's per-member errors (Panel.votes' third value) to the stats
function Panel.recordPairs(st, wrongs: { boolean })
	local k = #wrongs
	for j = 1, k do
		if wrongs[j] then
			st.memberWrong[j] = (st.memberWrong[j] or 0) + 1
			for l = j + 1, k do
				if wrongs[l] then
					local key = j * 1000 + l
					st.pairBoth[key] = (st.pairBoth[key] or 0) + 1
				end
			end
		end
	end
end

-- Kohli's estimator: phi (the Pearson correlation of two binary error
-- vectors) for each member pair over the `st.cases` cases, averaged over all
-- pairs, over pairs from different families, and over pairs from one family
-- (a pair whose phi is undefined, because a member was never or always
-- wrong, is left out). Returns phiAll, phiCross, phiWithin (nil if no pairs).
function Panel.pairPhi(st, fams: { number }): (number?, number?, number?)
	local n = st.cases
	local sums = { all = { 0, 0 }, cross = { 0, 0 }, within = { 0, 0 } }
	local k = #fams
	for j = 1, k do
		for l = j + 1, k do
			local pj = (st.memberWrong[j] or 0) / n
			local pl = (st.memberWrong[l] or 0) / n
			local denom = pj * (1 - pj) * pl * (1 - pl)
			if n > 0 and denom > 0 then
				local both = (st.pairBoth[j * 1000 + l] or 0) / n
				local phi = (both - pj * pl) / math.sqrt(denom)
				local which = fams[j] == fams[l] and "within" or "cross"
				for _, key in { "all", which } do
					sums[key][1] += phi
					sums[key][2] += 1
				end
			end
		end
	end
	local function mean(x)
		return x[2] > 0 and x[1] / x[2] or nil
	end
	return mean(sums.all), mean(sums.cross), mean(sums.within)
end

-- empirical member error rate and within-panel pairwise error correlation
function Panel.summary(st)
	local p = st.votes > 0 and st.wrong / st.votes or 0
	local both = st.pairs > 0 and st.pairsWrong / st.pairs or 0
	local corr = (p > 0 and p < 1 and st.pairs > 0) and (both - p * p) / (p * (1 - p)) or 0
	return {
		memberError = p,
		pairCorr = corr,
		panelError = st.decided > 0 and st.decisionsWrong / st.decided or 0,
		escalateShare = st.cases > 0 and st.escalated / st.cases or 0,
	}
end

return Panel
