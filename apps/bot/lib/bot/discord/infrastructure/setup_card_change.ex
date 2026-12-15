defmodule Bot.Discord.Infrastructure.SetupCardChange do
  @moduledoc """
  How an interaction that changes one thing of the event from its setup
  card is answered once the interaction handling resolved the acting
  Person: the submission of a form opened from the card, for its place
  (`SetPlaceSubmission`), its date (`SetDateSubmission`,
  `RescheduleSubmission`) or the opening of its date poll
  (`OpenDatePollSubmission`), the click on a button of the card, for
  the close of that poll (`CloseDatePollButton`), or the pick of a date
  option in the dropdown its Pick date answers with (`PickDateSelect`),
  whose message becomes the card. The change is asked of
  the server for that Person, then the setup card is redrawn from the
  event the server answered, or, when the change was not made, the card is
  left as it was, still true as of its last draw, and a private message
  beside it says why, with the buttons the change offers under it, if
  any, the interaction ending refused with the reason, by its name alone
  when it carries more, such as the server's words. A change the
  server made without answering the event, after which the event could
  not be read, is made all the same: the member is told so, and to
  refresh the card, the interaction ending done.

  The change, reading the form included, is a risky step: a crash still
  gets the member an answer, and is logged without the arguments its stack
  frames carry, which hold what the member typed. Drawing the card is one
  too, apart from the change: a crash drawing it once the server made the
  change says the change is made and to refresh the card. An answer
  Discord refuses, or whose call crashes, is logged. No line holds what
  the member typed.
  """

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.ButtonRow
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.InteractionOutcome
  alias Bot.Discord.Infrastructure.SetupCardMessage
  alias Nostrum.Struct.Interaction

  require Logger

  # Discord's component types: a text input, and the Label that wraps a
  # form's component.
  @text_input 4
  @label 18

  # Discord's interaction types for the use of a message component and for
  # the submission of a form, and its component type for a string select.
  @message_component 3
  @form_submission 5
  @string_select 3

  @typedoc """
  The change an interaction makes: `what` it changes, in words for the
  log and the answers (`"place"`, `"date"`); `doing`, the change in
  words for the log (`"setting the place"`, `"setting the date"`,
  `"rescheduling"`, `"closing the date poll"`, `"picking the date"`), and `done`, what was
  done to it (`"set"`, `"moved"`), so an operator tells the changes
  apart; `make`, which reads what the member typed in the form, if any,
  and asks the server for it for the Person, and answers the event as
  stored, why not, or `:made_event_unread` when the change is made but
  the event it left could not be read; `failure`, what the member is
  told when it was not made, `failure_controls`, the buttons under it,
  none when left out, and `failure_shows`, an embed under it, such as
  what the member entered, for a Try again to read back, none when left
  out or nil; and `card_not_redrawn`, what they are told when it was
  made but the card could not be drawn.
  """
  @type change :: %{
          required(:what) => String.t(),
          required(:doing) => String.t(),
          required(:done) => String.t(),
          required(:make) => (String.t() ->
                                {:ok, Event.t()}
                                | :made_event_unread
                                | {:error, term()}),
          required(:failure) => (term() -> String.t()),
          optional(:failure_controls) => (term() -> [ButtonRow.control()]),
          optional(:failure_shows) => (term() -> map() | nil),
          required(:card_not_redrawn) => String.t()
        }

  @doc """
  Makes `change` for the Person `person_id`, whose submission, click or pick is
  `interaction`, and answers it.
  """
  @spec make(Interaction.t(), String.t(), change()) :: InteractionOutcome.t()
  def make(interaction, person_id, change) do
    case made(interaction, person_id, change) do
      {:ok, event} ->
        case card(interaction, event, change) do
          {:ok, edit} ->
            redraw_card(interaction, edit, change, :done)

          :crashed ->
            say(interaction, change.card_not_redrawn, change, "is #{change.done}", :done)
        end

      # The server client logged why the event was not read.
      :made_event_unread ->
        say(interaction, change.card_not_redrawn, change, "is #{change.done}", :done)

      {:error, reason} ->
        not_made(interaction, change, reason)
    end
  end

  @doc """
  Answers `interaction` that `change` was not made, for `reason`: a
  private message beside the card says why, and the interaction ends
  refused with the reason.
  """
  @spec not_made(
          Interaction.t(),
          %{
            :what => String.t(),
            :doing => String.t(),
            :done => String.t(),
            :failure => (term() -> String.t()),
            optional(atom()) => term()
          },
          term()
        ) ::
          InteractionOutcome.t()
  def not_made(interaction, change, reason) do
    controls =
      case change do
        %{failure_controls: failure_controls} -> failure_controls.(reason)
        _no_controls -> []
      end

    shown =
      case change do
        %{failure_shows: failure_shows} -> List.wrap(failure_shows.(reason))
        _nothing_shown -> []
      end

    say(
      interaction,
      {change.failure.(reason), controls, shown},
      change,
      "was not #{change.done}",
      {:refused, reason_atom(reason)}
    )
  end

  # An interaction ends with an atom the bot chose
  # (`t:Bot.Discord.Infrastructure.InteractionOutcome.reason/0`): a reason
  # that carries more, the server's words or a line's number, ends with
  # its name alone, and the member is told the rest.
  defp reason_atom(reason) when is_atom(reason), do: reason
  defp reason_atom(reason) when is_tuple(reason), do: elem(reason, 0)

  defp made(interaction, person_id, change) do
    change.make.(person_id)
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "#{capitalized(change.doing)} of the event of the #{subject(interaction)} crashed: " <>
          crash
      )

      {:error, :crashed}
  end

  # The interaction as the log names it, as the routers do.
  defp subject(interaction), do: "#{kind(interaction)} #{interaction.id}"

  defp kind(%{type: @form_submission}), do: "form submission"

  defp kind(%{type: @message_component, data: %{component_type: @string_select}}),
    do: "dropdown interaction"

  defp kind(%{type: @message_component}), do: "button interaction"

  defp capitalized(<<first::utf8, rest::binary>>), do: String.upcase(<<first::utf8>>) <> rest

  defp card(interaction, event, change) do
    {:ok, event |> SetupCard.card(DateTime.utc_now()) |> SetupCardMessage.edit()}
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Drawing the setup card of event #{event.event_id}, whose #{change.what} the " <>
          "#{subject(interaction)} #{change.done}, crashed: #{crash}"
      )

      :crashed
  end

  defp put_unless_empty(message, _key, []), do: message
  defp put_unless_empty(message, key, value), do: Map.put(message, key, value)

  # `how` says how the change went, for the log. A message with no button
  # under it leaves the components out, and one that shows nothing the
  # embeds.
  defp say(interaction, content, change, how, answer) when is_binary(content),
    do: say(interaction, {content, [], []}, change, how, answer)

  defp say(interaction, {content, controls, embeds}, change, how, answer) do
    message =
      %{content: content, flags: 64}
      |> put_unless_empty(:components, ButtonRow.components(controls))
      |> put_unless_empty(:embeds, embeds)

    # Nostrum answers {:ok} when it does not wait for the created message.
    case DiscordCall.guarded(fn ->
           discord_api().create_followup_message(interaction, message)
         end) do
      {:ok} ->
        answer

      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not say that the #{change.what} of the #{subject(interaction)} " <>
            "#{how}: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that says the #{change.what} of the " <>
            "#{subject(interaction)} #{how} crashed, so whether Discord got it is unknown: " <>
            crash
        )

        {:answer_unknown, answer}
    end
  end

  # The submission, click or pick is a new interaction, so Discord lets the bot
  # edit the card it came from for 15 minutes from now.
  defp redraw_card(interaction, edit, change, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not redraw the setup card of the #{subject(interaction)} " <>
            "after #{change.doing}: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that redraws the setup card of the " <>
            "#{subject(interaction)} after #{change.doing} crashed, so whether Discord " <>
            "got it is unknown: " <> crash
        )

        {:answer_unknown, answer}
    end
  end

  @doc """
  The event a change answered, with its date poll when it picks a date:
  the server answers a change with the event alone, and a card shows the
  poll of an event picking a date where its date was, so such an event is
  read again, as the Person `person_id` may see it (the port's
  `get_event`). One that cannot be read, which the server client logged,
  is `:made_event_unread`: the change is made all the same.
  """
  @spec with_date_poll(Event.t(), String.t()) :: {:ok, Event.t()} | :made_event_unread
  def with_date_poll(%Event{status: "picking_a_date", event_id: event_id}, person_id),
    do: event_read_again(event_id, person_id)

  def with_date_poll(%Event{} = event, _person_id), do: {:ok, event}

  @doc """
  The event `event_id` read again, as the Person `person_id` may see it,
  for the card of a change the server answered without the event, such as
  the opening or the close of its date poll. One that cannot be read,
  which the server client logged, is `:made_event_unread`: the change is
  made all the same.
  """
  @spec event_read_again(String.t(), String.t()) :: {:ok, Event.t()} | :made_event_unread
  def event_read_again(event_id, person_id) do
    with {:error, _logged} <- server().get_event(event_id, person_id),
         do: :made_event_unread
  end

  @doc """
  What the member typed in the form of `interaction`, by each text input's
  custom ID: Discord hands a form back as it was opened, as action rows
  of one text input each, or as Labels each wrapping one component, of
  which the text inputs are read here.
  """
  @spec submitted(Interaction.t()) :: %{String.t() => String.t()}
  def submitted(interaction) do
    for %{type: @text_input} = input <- inputs(interaction),
        into: %{},
        do: {input.custom_id, input.value || ""}
  end

  @doc """
  What the member picked in the form of `interaction`, by the custom ID
  of each component that takes several values, such as a checkbox group:
  the values of the boxes checked, none for a group handed back without
  any.
  """
  @spec picked(Interaction.t()) :: %{String.t() => [String.t()]}
  def picked(interaction) do
    for %{type: type} = input when type != @text_input <- inputs(interaction),
        into: %{},
        do: {input.custom_id, input.values || []}
  end

  # The components a member fills in: those of each action row, and the
  # one each Label wraps.
  defp inputs(interaction) do
    Enum.flat_map(interaction.data.components || [], fn
      %{type: @label, component: component} -> List.wrap(component)
      row -> row.components || []
    end)
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
  defp server, do: Application.fetch_env!(:bot, :server)
end
