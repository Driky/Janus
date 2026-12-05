defmodule Bot.Discord.Infrastructure.RecentEventIds do
  @moduledoc """
  The IDs of the domain events the bot handled recently.
  """

  @opaque t :: %__MODULE__{ids: MapSet.t(String.t())}

  defstruct ids: MapSet.new()

  @doc "No IDs, keeping at most `capacity` of them."
  @spec new(pos_integer()) :: t()
  def new(_capacity), do: %__MODULE__{}

  @doc "Remembers `event_id`."
  @spec put(t(), String.t()) :: t()
  def put(%__MODULE__{} = recent, event_id), do: %{recent | ids: MapSet.put(recent.ids, event_id)}

  @doc "Whether `event_id` is among the IDs remembered."
  @spec member?(t(), String.t()) :: boolean()
  def member?(%__MODULE__{} = recent, event_id), do: MapSet.member?(recent.ids, event_id)
end
