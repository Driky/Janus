defmodule Bot.Discord.Domain.ModeChoice do
  @moduledoc """
  The choice of a new event's mode, which the New event button and
  `/event new` answer with, privately: its text and its two buttons,
  Fixed date, which opens the New event form (`draft_event`), and Call
  for interest, which opens the Call for interest form
  (`draft_call_for_interest`), see `Bot.Discord.Domain.DraftEventForm`.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DraftEventForm

  @typedoc "A button of the choice: its label and the ID it carries."
  @type button :: %{label: String.t(), button_id: ButtonId.t()}

  @content "How do you want to start your event? Fixed date: you know when it takes place. " <>
             "Call for interest: see who would come before you fix the date, with a " <>
             "tentative date or none."

  # Never renamed: a message a member has open carries them (see the
  # README's "Buttons"). A button's actions are routed apart from a form's,
  # so each button shares the name of the form it opens.
  @fixed_date "draft_event"
  @call_for_interest "draft_call_for_interest"

  @doc "The choice's text."
  @spec content() :: String.t()
  def content, do: @content

  @doc "The choice's buttons, Fixed date then Call for interest."
  @spec buttons() :: [button(), ...]
  def buttons do
    for {label, mode} <- [{"Fixed date", :fixed_date}, {"Call for interest", :call_for_interest}] do
      {:ok, button_id} = ButtonId.new(action(mode))
      %{label: label, button_id: button_id}
    end
  end

  @doc """
  The action of the button that opens the form of the mode `mode`. Never
  renamed: a message a member has open carries it.
  """
  @spec action(DraftEventForm.mode()) :: String.t()
  def action(:fixed_date), do: @fixed_date
  def action(:call_for_interest), do: @call_for_interest

  @doc "The mode whose form the button of the action `action` opens."
  @spec mode(String.t()) :: DraftEventForm.mode()
  def mode(@fixed_date), do: :fixed_date
  def mode(@call_for_interest), do: :call_for_interest
end
