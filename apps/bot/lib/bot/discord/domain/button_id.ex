defmodule Bot.Discord.Domain.ButtonId do
  @moduledoc """
  What a button the bot posts stands for: the action a click asks for and,
  for a button tied to an event, that event's ID, and, for a button drawn
  for the date of a scheduled event (Going and Can't make it), the number
  of that date, the event's `schedule_event_version` when it was drawn
  (`<action>:<event_id>:<schedule_event_version>`), so a click on a button
  drawn for a date the event no longer has is told apart. Discord hands
  the bot back only the button's custom ID on a click, so the custom ID
  alone decides where the click goes, never anything the bot remembers.

  Only `new/1`, `new/2`, `new/3` and `decode/1` build one, so every button
  ID the bot encodes has a valid action, event ID and number and fits in
  a custom ID. The type is opaque: read it with `action/1`, `event_id/1`
  and `schedule_event_version/1`.
  """

  alias Bot.Discord.Domain.EventId

  @enforce_keys [:action, :event_id]
  defstruct [:action, :event_id, schedule_event_version: nil]

  @opaque t :: %__MODULE__{
            action: String.t(),
            event_id: String.t() | nil,
            schedule_event_version: pos_integer() | nil
          }

  @type error ::
          :invalid_action
          | :invalid_event_id
          | :invalid_schedule_event_version
          | :too_long
          | :malformed

  # Discord's limit on a custom ID.
  @max_custom_id_length 100

  # Lowercase snake case, so an action never holds the colon that separates
  # it from the event ID, of at most 63 characters: with the colon and a
  # 36-character event ID, a custom ID stays within Discord's 100.
  @action_format ~r/\A[a-z][a-z0-9_]{0,62}\z/

  @doc "A button not tied to an event, such as the pinned post's."
  @spec new(String.t()) :: {:ok, t()} | {:error, error()}
  def new(action), do: new_button_id(action, nil)

  @doc "A button tied to the event `event_id`, such as a status card's."
  @spec new(String.t(), String.t()) :: {:ok, t()} | {:error, error()}
  def new(action, event_id) when is_binary(event_id), do: new_button_id(action, event_id)

  # nil included: a button built here is tied to an event, so it must have
  # its ID. new/1 builds the button tied to none.
  def new(_action, _not_an_event_id), do: {:error, :invalid_event_id}

  @doc """
  A button tied to the event `event_id` and drawn for the date numbered
  `schedule_event_version`, a positive integer, such as a scheduled
  event's Going. Refused when its custom ID would pass Discord's 100
  characters (`:too_long`).
  """
  @spec new(String.t(), String.t(), pos_integer()) :: {:ok, t()} | {:error, error()}
  def new(action, event_id, schedule_event_version)
      when is_integer(schedule_event_version) and schedule_event_version > 0 do
    with {:ok, button_id} <- new(action, event_id) do
      dated = %{button_id | schedule_event_version: schedule_event_version}

      if byte_size(encode(dated)) <= @max_custom_id_length,
        do: {:ok, dated},
        else: {:error, :too_long}
    end
  end

  def new(_action, _event_id, _not_a_number), do: {:error, :invalid_schedule_event_version}

  @doc "The action a click on the button asks for."
  @spec action(t()) :: String.t()
  def action(%__MODULE__{action: action}), do: action

  @doc "The ID of the event the button is tied to, or `nil` for none."
  @spec event_id(t()) :: String.t() | nil
  def event_id(%__MODULE__{event_id: event_id}), do: event_id

  @doc """
  The number of the date the button was drawn for, or `nil` for a button
  drawn for none.
  """
  @spec schedule_event_version(t()) :: pos_integer() | nil
  def schedule_event_version(%__MODULE__{schedule_event_version: version}), do: version

  @doc "The custom ID Discord stores on the button."
  @spec encode(t()) :: String.t()
  def encode(%__MODULE__{action: action, event_id: nil}), do: action

  def encode(%__MODULE__{action: action, event_id: event_id, schedule_event_version: nil}),
    do: "#{action}:#{event_id}"

  def encode(%__MODULE__{action: action, event_id: event_id, schedule_event_version: version}),
    do: "#{action}:#{event_id}:#{version}"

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
      [action, event_id, version] -> dated(action, event_id, version)
      _segments -> {:error, :malformed}
    end
  end

  def decode(_custom_id), do: {:error, :malformed}

  # A number as encode/1 writes it: decimal digits with no leading zero.
  # Anything else is no custom ID the bot posted.
  defp dated(action, event_id, version) do
    if Regex.match?(~r/\A[1-9][0-9]{0,18}\z/, version),
      do: new(action, event_id, String.to_integer(version)),
      else: {:error, :malformed}
  end

  defp new_button_id(action, event_id) do
    cond do
      not Regex.match?(@action_format, action) -> {:error, :invalid_action}
      not valid_event_id?(event_id) -> {:error, :invalid_event_id}
      true -> {:ok, %__MODULE__{action: action, event_id: event_id}}
    end
  end

  defp valid_event_id?(nil = _no_event), do: true
  # A UUID as the server writes it (`EventId`).
  defp valid_event_id?(event_id), do: EventId.valid?(event_id)
end
