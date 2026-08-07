defmodule QuickBEAM.VM.Compiler.Lowering.Ops do
  @moduledoc "Per-opcode lowering: translates each QuickJS bytecode instruction into Erlang abstract-form expressions."

  alias QuickBEAM.VM.Compiler.Analysis.CFG

  alias QuickBEAM.VM.Compiler.Lowering.Ops.{
    Arithmetic,
    Calls,
    Classes,
    Control,
    Generators,
    Globals,
    Iterators,
    Locals,
    Objects,
    Stack,
    WithScope
  }

  # The eleven lowerers below used to sit in ONE `with` chain. Each returns
  # either `:not_handled` or a wide union of lowering results, and `with`
  # expands to nested cases — so Elixir 1.20's set-theoretic inference had to
  # explore the cross-product of eleven else-paths. That is combinatorial:
  # `Verifying QuickBEAM.VM.Compiler.Lowering.Ops` never terminated, growing
  # ~5 GB/min until the machine died (nymph-ai/nymphai#1069).
  #
  # Splitting the chain into three shallow groups bounds the nesting depth at
  # four, which the checker handles in seconds. Semantics are unchanged: a
  # group's `with` returns `:not_handled` only when every lowerer in it
  # declined, and otherwise short-circuits with the first real result — which
  # is exactly what the flat chain did. No closures and no dynamic dispatch,
  # so the hot path keeps its direct calls.

  @doc "Lowers one VM instruction into compiler state changes."
  def lower_instruction(
        {op, args},
        idx,
        next_entry,
        arg_count,
        state,
        stack_depths,
        constants,
        _entries,
        inline_targets
      ) do
    name = CFG.opcode_name(op)
    name_args = {name, args}

    with :not_handled <- lower_data(state, constants, arg_count, name_args),
         :not_handled <- lower_flow(state, idx, next_entry, stack_depths, inline_targets, name_args),
         :not_handled <- lower_structural(state, next_entry, stack_depths, name_args) do
      unsupported(name_args)
    end
  end

  defp lower_data(state, constants, arg_count, name_args) do
    with :not_handled <- Stack.lower(state, constants, arg_count, name_args),
         :not_handled <- Locals.lower(state, name_args),
         :not_handled <- Globals.lower(state, name_args),
         :not_handled <- Arithmetic.lower(state, name_args) do
      :not_handled
    end
  end

  defp lower_flow(state, idx, next_entry, stack_depths, inline_targets, name_args) do
    with :not_handled <- Objects.lower(state, name_args),
         :not_handled <- Calls.lower(state, idx, name_args),
         :not_handled <-
           Control.lower(state, idx, next_entry, stack_depths, inline_targets, name_args) do
      :not_handled
    end
  end

  defp lower_structural(state, next_entry, stack_depths, name_args) do
    with :not_handled <- Iterators.lower(state, name_args),
         :not_handled <- Classes.lower(state, name_args),
         :not_handled <- Generators.lower(state, next_entry, stack_depths, name_args),
         :not_handled <- WithScope.lower(state, next_entry, stack_depths, name_args) do
      :not_handled
    end
  end

  defp unsupported({{:ok, :invalid}, _}), do: {:error, {:unsupported_opcode, :invalid}}
  defp unsupported({{:error, _} = error, _}), do: error
  defp unsupported({{:ok, op_name}, _}), do: {:error, {:unsupported_opcode, op_name}}
end
