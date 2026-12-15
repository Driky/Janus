defmodule Bot.Discord.Domain.ButtonId do
  @moduledoc """
  What a button the bot posts stands for: the action a click asks for and,
  for a button tied to an event, that event's ID, and, for a button drawn
  for the date of a scheduled event (Going and Can't make it), the number
  of that date, the event's `schedule_event_version` when it was drawn
  (`<action>:<event_id>:<schedule_event_version>`), so a click on a button
  drawn for a date the event no longer has is told apart; and, for a
  button drawn for a date poll (Close poll), that poll's ID
  (`<action>:<event_id>:<date_poll_id>`), so a click on one drawn for a
  poll replaced since is told apart. Discord hands
  the bot back only the button's custom ID on a click, so the custom ID
  alone decides where the click goes, never anything the bot remembers.

  Only `new/1`, `new/2`, `new/3`, `new_for_date_poll/3` and `decode/1`
  build one, so every button ID the bot encodes has a valid action, event
  ID, number and date poll ID and fits in a custom ID. The type is opaque:
  read it with `action/1`, `event_id/1`, `schedule_event_version/1` and
  `date_poll_id/1`.
  """

  alias Bot.Discord.Domain.EventId

  @enforce_keys [:action, :event_id]
  defstruct [:action, :event_id, schedule_event_version: nil, date_poll_id: nil]

  @opaque t :: %__MODULE__{
            action: String.t(),
            event_id: String.t() | nil,
            schedule_event_version: pos_integer() | nil,
            date_poll_id: String.t() | nil
          }

  @type error ::
          :invalid_action
          | :invalid_event_id
          | :invalid_schedule_event_version
          | :invalid_date_poll_id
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
    with {:ok, button_id} <- new(action, event_id),
         do: fitting(%{button_id | schedule_event_version: schedule_event_version})
  end

  def new(_action, _event_id, _not_a_number), do: {:error, :invalid_schedule_event_version}

  @doc """
  A button tied to the event `event_id` and drawn for its date poll
  `date_poll_id`, such as Close poll. Refused when the poll's ID is no
  UUID as the server writes it (`:invalid_date_poll_id`), or when its
  custom ID would pass Discord's 100 characters (`:too_long`).
  """
  @spec new_for_date_poll(String.t(), String.t(), String.t()) :: {:ok, t()} | {:error, error()}
  def new_for_date_poll(action, event_id, date_poll_id) do
    with {:ok, button_id} <- new(action, event_id) do
      if uuid?(date_poll_id),
        do: fitting(%{button_id | date_poll_id: date_poll_id}),
        else: {:error, :invalid_date_poll_id}
    end
  end

  defp fitting(button_id) do
    if byte_size(encode(button_id)) <= @max_custom_id_length,
      do: {:ok, button_id},
      else: {:error, :too_long}
  end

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

  @doc """
  The ID of the date poll the button was drawn for, or `nil` for a button
  drawn for none.
  """
  @spec date_poll_id(t()) :: String.t() | nil
  def date_poll_id(%__MODULE__{date_poll_id: date_poll_id}), do: date_poll_id

  @doc "The custom ID Discord stores on the button."
  @spec encode(t()) :: String.t()
  def encode(%__MODULE__{action: action, event_id: nil}), do: action

  def encode(%__MODULE__{action: action, event_id: event_id, date_poll_id: date_poll_id})
      when is_binary(date_poll_id),
      do: "#{action}:#{event_id}:#{date_poll_id}"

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
      [action, event_id, drawn_for] -> drawn_for(action, event_id, drawn_for)
      _segments -> {:error, :malformed}
    end
  end

  def decode(_custom_id), do: {:error, :malformed}

  # What the button was drawn for, as encode/1 writes it: a date poll's ID,
  # a UUID, or a date's number, decimal digits with no leading zero, too few
  # to be taken for a UUID. Anything else is no custom ID the bot posted.
  defp drawn_for(action, event_id, drawn_for) do
    cond do
      uuid?(drawn_for) ->
        new_for_date_poll(action, event_id, drawn_for)

      Regex.match?(~r/\A[1-9][0-9]{0,18}\z/, drawn_for) ->
        new(action, event_id, String.to_integer(drawn_for))

      true ->
        {:error, :malformed}
    end
  end

  defp new_button_id(action, event_id) do
    cond do
      not Regex.match?(@action_format, action) -> {:error, :invalid_action}
      not valid_event_id?(event_id) -> {:error, :invalid_event_id}
      true -> {:ok, %__MODULE__{action: action, event_id: event_id}}
    end
  end

  defp valid_event_id?(nil = _no_event), do: true
  defp valid_event_id?(event_id), do: uuid?(event_id)

  # A UUID as the server writes every ID of its own (`EventId`).
  defp uuid?(id), do: EventId.valid?(id)
end
