defmodule Bot.Discord.Domain.ButtonId do
  @moduledoc """
  What a button the bot posts stands for: the action a click asks for and,
  for a button tied to an event, that event's ID. Discord hands the bot
  back only the button's custom ID on a click, so the custom ID alone
  decides where the click goes, never anything the bot remembers.
  """

  @enforce_keys [:action, :event_id]
  defstruct [:action, :event_id]

  @type t :: %__MODULE__{action: String.t(), event_id: String.t() | nil}

  @doc "A button not tied to an event, such as the pinned post's."
  @spec new(String.t()) :: {:ok, t()}
  def new(action), do: {:ok, %__MODULE__{action: action, event_id: nil}}

  @doc "A button tied to the event `event_id`, such as a status card's."
  @spec new(String.t(), String.t()) :: {:ok, t()}
  def new(action, event_id), do: {:ok, %__MODULE__{action: action, event_id: event_id}}

  @doc "The custom ID Discord stores on the button."
  @spec encode(t()) :: String.t()
  def encode(%__MODULE__{action: action, event_id: nil}), do: action
  def encode(%__MODULE__{action: action, event_id: event_id}), do: "#{action}:#{event_id}"

  @doc "The button ID a custom ID from Discord stands for."
  @spec decode(String.t()) :: {:ok, t()}
  def decode(custom_id) do
    case String.split(custom_id, ":") do
      [action] -> new(action)
      [action, event_id] -> new(action, event_id)
    end
  end
end
