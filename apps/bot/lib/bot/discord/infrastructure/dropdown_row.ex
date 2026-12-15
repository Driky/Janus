defmodule Bot.Discord.Infrastructure.DropdownRow do
  @moduledoc """
  A dropdown as Discord components: a string select (component type 3)
  carrying its encoded button ID, in an action row of its own. The event
  list, the Dates tab and the answer to Pick date render their dropdown
  through it.
  """

  alias Bot.Discord.Domain.ButtonId

  @action_row 1
  @string_select 3

  @typedoc """
  A dropdown to draw: its button ID, its placeholder, its options, and how
  few and how many of them may be picked, exactly one unless given, which
  is what Discord takes when a select does not say.
  """
  @type picker :: %{
          required(:button_id) => ButtonId.t(),
          required(:placeholder) => String.t(),
          required(:options) => [map(), ...],
          optional(:min_values) => non_neg_integer(),
          optional(:max_values) => pos_integer()
        }

  @doc """
  The dropdown `picker`, as plain data with its button ID, for a message's
  components; no component at all for none, since Discord refuses an
  action row with no component in it.
  """
  @spec components(picker() | nil) :: [map()]
  def components(nil = _no_dropdown), do: []

  def components(picker) do
    select =
      picker
      |> Map.take([:placeholder, :options, :min_values, :max_values])
      |> Map.merge(%{type: @string_select, custom_id: ButtonId.encode(picker.button_id)})

    [%{type: @action_row, components: [select]}]
  end
end
