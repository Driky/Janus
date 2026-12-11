defmodule Bot.Discord.Domain.ButtonId do
  @moduledoc """
  What a button the bot posts stands for: the action a click asks for and,
  for a button tied to an event, that event's ID. Discord hands the bot
  back only the button's custom ID on a click, so the custom ID alone
  decides where the click goes, never anything the bot remembers.

  Only `new/1`, `new/2` and `decode/1` build one, so every button ID the
  bot encodes has a valid action and event ID and fits in a custom ID. The
  type is opaque: read it with `action/1` and `event_id/1`.
  """

  @enforce_keys [:action, :event_id]
  defstruct [:action, :event_id]

  @opaque t :: %__MODULE__{action: String.t(), event_id: String.t() | nil}

  @type error :: :invalid_action | :invalid_event_id | :malformed

  # Discord's limit on a custom ID.
  @max_custom_id_length 100

  # Lowercase snake case, so an action never holds the colon that separates
  # it from the event ID, of at most 63 characters: with the colon and a
  # 36-character event ID, a custom ID stays within Discord's 100.
  @action_format ~r/\A[a-z][a-z0-9_]{0,62}\z/

  # A UUID as the server writes it: lowercase hex in groups of 8, 4, 4, 4
  # and 12. The server mints version 7, but the bot needs only the form.
  @event_id_format ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/

  @doc "A button not tied to an event, such as the pinned post's."
  @spec new(String.t()) :: {:ok, t()} | {:error, error()}
  def new(action), do: new_button_id(action, nil)

  @doc "A button tied to the event `event_id`, such as a status card's."
  @spec new(String.t(), String.t()) :: {:ok, t()} | {:error, error()}
  def new(action, event_id) when is_binary(event_id), do: new_button_id(action, event_id)

  # nil included: a button built here is tied to an event, so it must have
  # its ID. new/1 builds the button tied to none.
  def new(_action, _not_an_event_id), do: {:error, :invalid_event_id}

  @doc "The action a click on the button asks for."
  @spec action(t()) :: String.t()
  def action(%__MODULE__{action: action}), do: action

  @doc "The ID of the event the button is tied to, or `nil` for none."
  @spec event_id(t()) :: String.t() | nil
  def event_id(%__MODULE__{event_id: event_id}), do: event_id

  @doc "The custom ID Discord stores on the button."
  @spec encode(t()) :: String.t()
  def encode(%__MODULE__{action: action, event_id: nil}), do: action
  def encode(%__MODULE__{action: action, event_id: event_id}), do: "#{action}:#{event_id}"

  @doc """
  The button ID a custom ID from Discord stands for. Discord hands back
  whatever a message carries, so anything that is not a custom ID the bot
  could have encoded is an error, never an exception.
  """
  @spec decode(term()) :: {:ok, t()} | {:error, error()}
  def decode(custom_id)
      when is_binary(custom_id) and byte_size(custom_id) <= @max_custom_id_length do
    case String.split(custom_id, ":") do
      [action] -> new(action)
      [action, event_id] -> new(action, event_id)
      _segments -> {:error, :malformed}
    end
  end

  def decode(_custom_id), do: {:error, :malformed}

  defp new_button_id(action, event_id) do
    cond do
      not Regex.match?(@action_format, action) -> {:error, :invalid_action}
      not valid_event_id?(event_id) -> {:error, :invalid_event_id}
      true -> {:ok, %__MODULE__{action: action, event_id: event_id}}
    end
  end

  defp valid_event_id?(nil = _no_event), do: true
  defp valid_event_id?(event_id), do: event_id?(event_id)

  @doc """
  Whether `value` is an event ID as the server writes it, the form a
  button's event ID takes: a UUID, lowercase and hyphenated.
  """
  @spec event_id?(term()) :: boolean()
  def event_id?(value), do: is_binary(value) and Regex.match?(@event_id_format, value)
end
