defmodule Bot.Discord.Infrastructure.OverviewTabMessage do
  @moduledoc """
  The Overview tab of the personal event view
  (`Bot.Discord.Domain.OverviewTab`) as the edit of a private reply: an
  embed, whose field values Discord renders timestamp markup and
  mentions in, a mention notifying nobody there, and the tab's buttons in
  one action row (`Bot.Discord.Infrastructure.ButtonRow`). Details opens
  the tab and Refresh redraws it through this one edit, so both show the
  same card.
  """

  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Infrastructure.ButtonRow

  @doc "The edit that shows `tab`, replacing whatever the reply held."
  @spec edit(OverviewTab.t()) :: map()
  def edit(tab) do
    %{
      content: "",
      embeds: [
        %{
          title: tab.title,
          fields: Enum.map(tab.fields, &%{name: &1.name, value: &1.value}),
          footer: %{text: tab.footer}
        }
      ],
      components: ButtonRow.components(tab.controls)
    }
  end
end
