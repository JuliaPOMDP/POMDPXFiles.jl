# Small MOMDPs with known answers. The visible state x is 1 or 2 and the hidden state y is 1 or
# 2 and never changes. Rewards are nonzero in the terminal states on purpose: POMDPs.jl defines
# the value of a terminal state as 0, so these rewards must never reach the solver.
abstract type TwoStepMOMDP <: MOMDP{Int,Int,Int,Int} end

POMDPs.isterminal(m::TwoStepMOMDP, s::Tuple{Int,Int}) = s in m.terminals
POMDPs.discount(::TwoStepMOMDP) = 0.9
POMDPs.actions(::TwoStepMOMDP) = 1:2
POMDPs.actionindex(::TwoStepMOMDP, a::Int) = a
POMDPs.observations(::TwoStepMOMDP) = 1:2
POMDPs.obsindex(::TwoStepMOMDP, o::Int) = o
MOMDPs.states_x(::TwoStepMOMDP) = 1:2
MOMDPs.states_y(::TwoStepMOMDP) = 1:2
MOMDPs.stateindex_x(::TwoStepMOMDP, x::Int) = x
MOMDPs.stateindex_x(::TwoStepMOMDP, s::Tuple{Int,Int}) = s[1]
MOMDPs.stateindex_y(::TwoStepMOMDP, y::Int) = y
MOMDPs.stateindex_y(::TwoStepMOMDP, s::Tuple{Int,Int}) = s[2]
MOMDPs.initialstate_x(::TwoStepMOMDP) = Deterministic(1)
MOMDPs.initialstate_y(::TwoStepMOMDP, x::Int) = Uniform(1:2)
MOMDPs.transition_y(::TwoStepMOMDP, s::Tuple{Int,Int}, a::Int, xp::Int) = Deterministic(s[2])

# x goes 1 -> 2 deterministically and every reward is 1. If all of x = 2 is terminal, the value
# at x = 1 is exactly 1. If only (2, 1) is terminal, it is 1 for y = 1 and 1/(1 - 0.9) = 10 for
# y = 2, so 5.5 for the uniform initial belief.
struct ConstantRewardMOMDP <: TwoStepMOMDP
    terminals::Vector{Tuple{Int,Int}}
end
MOMDPs.transition_x(::ConstantRewardMOMDP, s::Tuple{Int,Int}, a::Int) = Deterministic(2)
POMDPs.reward(::ConstantRewardMOMDP, s::Tuple{Int,Int}, a::Int) = 1.0

# x = 1 moves to 2 with probability 0.75, and only reward(m, s, a, sp) is defined. The expected
# reward at x = 1 is 0.25*1 + 0.75*2 = 1.75, plus 10 for action 2.
struct NextStateRewardMOMDP <: TwoStepMOMDP
    terminals::Vector{Tuple{Int,Int}}
end
MOMDPs.transition_x(::NextStateRewardMOMDP, s::Tuple{Int,Int}, a::Int) =
    s[1] == 1 ? SparseCat([1, 2], [0.25, 0.75]) : Deterministic(2)
POMDPs.reward(::NextStateRewardMOMDP, s::Tuple{Int,Int}, a::Int, sp::Tuple{Int,Int}) =
    sp[1] + 10.0 * (a == 2)

POMDPs.observation(::Union{ConstantRewardMOMDP,NextStateRewardMOMDP}, a::Int, sp::Tuple{Int,Int}) = Deterministic(1)

# `observation` is only defined with the (s, a, sp) arguments, which the writer does not support.
struct BadObsMOMDP <: TwoStepMOMDP
    terminals::Vector{Tuple{Int,Int}}
end
MOMDPs.transition_x(::BadObsMOMDP, s::Tuple{Int,Int}, a::Int) = Deterministic(2)
POMDPs.reward(::BadObsMOMDP, s::Tuple{Int,Int}, a::Int) = 1.0
POMDPs.observation(::BadObsMOMDP, s::Tuple{Int,Int}, a::Int, sp::Tuple{Int,Int}) = Deterministic(1)

# Write the reward function of `m` and read it back as `Dict("a0 s0 s0" => r)`. Also return the
# number of progress steps taken.
function written_rewards(m)
    progress = POMDPXFiles.Progress(100; output=devnull)
    text = mktemp() do path, io
        POMDPXFiles.reward_xml(m, POMDPXFile("unused.pomdpx"), io, progress)
        close(io)
        read(path, String)
    end
    entry = r"<Instance>([^<]*)</Instance>\s*<ValueTable>([^<]*)</ValueTable>"
    rewards = Dict(String(e.captures[1]) => parse(Float64, e.captures[2]) for e in eachmatch(entry, text))
    return rewards, progress.counter
end

# Reward of each (x, y, a). Entries left out of a POMDPX file have the value 0.
function reward_table(m::MOMDP)
    r, _ = written_rewards(m)
    return [get(r, "a$(a-1) s$(x-1) s$(y-1)", 0.0) for x in 1:2, y in 1:2, a in 1:2]
end

function reward_table(p::POMDP_of_Discrete_MOMDP)
    r, _ = written_rewards(p)
    return [get(r, "a$(a-1) s$(stateindex(p, (x, y))-1)", 0.0) for x in 1:2, y in 1:2, a in 1:2]
end

@testset "MOMDP terminal state rewards" begin
    all_y = [(2, 1), (2, 2)]
    some_y = [(2, 1)]

    @testset "all y terminal" begin
        m = ConstantRewardMOMDP(all_y)
        table = reward_table(m)
        @test table[1, :, :] == ones(2, 2)
        @test table[2, :, :] == zeros(2, 2)
        @test table == reward_table(POMDP_of_Discrete_MOMDP(m))
    end

    @testset "some y terminal" begin
        m = ConstantRewardMOMDP(some_y)
        table = reward_table(m)
        @test table[1, :, :] == ones(2, 2)
        @test table[2, 1, :] == zeros(2)
        @test table[2, 2, :] == ones(2)
        @test table == reward_table(POMDP_of_Discrete_MOMDP(m))
    end

    @testset "no terminal states" begin
        @test reward_table(ConstantRewardMOMDP([])) == ones(2, 2, 2)
    end

    @testset "reward(m, s, a, sp)" begin
        table = reward_table(NextStateRewardMOMDP(some_y))
        @test table[1, :, 1] ≈ [1.75, 1.75]
        @test table[1, :, 2] ≈ [11.75, 11.75]
        @test table[2, :, 1] == [0.0, 2.0]
        @test table[2, :, 2] == [0.0, 12.0]
    end

    @testset "progress count" begin
        # One step for each (x, y, a), whether or not the state is terminal
        for terminals in ([], some_y, all_y)
            _, n_steps = written_rewards(ConstantRewardMOMDP(terminals))
            @test n_steps == 2 * 2 * 2
        end
    end
end

@testset "MOMDP a, sp observation warning" begin
    logs, _ = Test.collect_test_logs() do
        @test_throws MethodError cd(mktempdir()) do
            write(BadObsMOMDP([]), POMDPXFile("bad_obs_test.pomdpx"))
        end
    end
    @test length(logs) == 1
    log = only(logs)
    @test log.level == Test.Logging.Warn
    @test occursin("observation distributions conditioned on a and sp", log.message)
    @test log.kwargs[:M] == BadObsMOMDP
    @test log.kwargs[:S] == Tuple{Int,Int}
    @test log.kwargs[:A] == Int
end
