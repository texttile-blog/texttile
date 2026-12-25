defmodule TexttileWeb.StatsComponents do
  @moduledoc """
  The blocks the numbers are drawn with: a bar per day, a row per
  source, and the way a count is written.

  The Stats screen shows them for the whole blog and the editor for
  one entry, so they live here and not in either of them. The design
  comes from the round-14 prototype.
  """

  use Phoenix.Component
  use Gettext, backend: TexttileWeb.Gettext

  @doc """
  One bar per step of the series, oldest left, with the two dates that
  bound it under the row. The bars are grey and the busiest one is ink,
  so the shape of the month reads without reading a number; the bar an
  admin opened wears the accent, the one selected state.

  `step` says what a bar is (`Texttile.Stats.step/1`): a series in
  months carries the year on its axis. With `pick`, every bar is a
  button that sends that event with the bar's first day, and the bar
  that is `open` is drawn in ink. Without it the bars are only drawn.

  A window nobody read holds no chart. Thirty flat stubs under an
  empty box say less than one line does, and they read as a fault.
  """
  attr :id, :string, required: true
  attr :series, :list, required: true
  attr :step, :atom, default: :day
  attr :pick, :string, default: nil
  attr :open, :map, default: nil

  def day_chart(assigns) do
    max = Enum.max(Enum.map(assigns.series, & &1.views), fn -> 0 end)
    assigns = assigns |> assign(:max, max) |> assign(:top, scale_top(max))

    ~H"""
    <p :if={@max == 0} class="note" id={"#{@id}Empty"}>
      {gettext(
        "Nothing counted in these days yet. The first reader who opens a page draws the first bar."
      )}
    </p>
    <div :if={@max > 0} class="day-chart-wrap relative isolate">
      <div class="relative">
        <%!-- the scale: a hairline at a round number just over the
           busiest bar and one at half of it, behind the bars and on into
           the gutter at the right, where their counts stand, so every
           label points at its line and no label sits on a bar --%>
        <span
          class="absolute left-0 right-0 top-[6px] border-t border-rule -z-10 pointer-events-none"
          aria-hidden="true"
        ></span>
        <span
          class="absolute -right-[32px] sm:-right-[44px] top-[-2px] w-[26px] sm:w-[34px] text-right text-[12px] leading-[16px] text-dim tabular-nums"
          id={"#{@id}Max"}
        >
          {number(@top)}
        </span>
        <span
          :if={@top > 1}
          class="absolute left-0 right-0 top-[80px] border-t border-rule -z-10 pointer-events-none"
          aria-hidden="true"
        ></span>
        <span
          :if={@top > 1}
          class="absolute -right-[32px] sm:-right-[44px] top-[72px] w-[26px] sm:w-[34px] text-right text-[12px] leading-[16px] text-dim tabular-nums"
          aria-hidden="true"
        >
          {number(div(@top, 2))}
        </span>
        <span
          class="absolute -right-[32px] sm:-right-[44px] top-[146px] w-[26px] sm:w-[34px] text-right text-[12px] leading-[16px] text-dim tabular-nums"
          aria-hidden="true"
        >
          0
        </span>
        <div id={@id} class="flex items-end gap-[3px] h-[154px] pt-[6px] pb-0">
          <%= for bar <- @series do %>
            <button
              :if={@pick}
              type="button"
              id={"bar-#{bar.from}"}
              class={[
                "flex-1 self-stretch flex items-end cursor-pointer rounded-t-[1px] sm:rounded-t-[2px]",
                @open && @open.from == bar.from && "on"
              ]}
              title={bar_title(bar)}
              phx-click={@pick}
              phx-value-day={bar.from}
            >
              <i
                class={[
                  "block w-full rounded-t-[1px] sm:rounded-t-[2px]",
                  bar.views > 0 && "min-h-[2px]",
                  bar_colour(bar.views, @max),
                  @open && @open.from == bar.from && "!bg-accent"
                ]}
                style={"height:#{height(bar.views, @top)}%"}
              ></i>
            </button>
            <i
              :if={is_nil(@pick)}
              class={[
                "flex-1 rounded-t-[1px] sm:rounded-t-[2px]",
                bar.views > 0 && "min-h-[2px]",
                bar_colour(bar.views, @max)
              ]}
              style={"height:#{height(bar.views, @top)}%"}
              title={bar_title(bar)}
            ></i>
          <% end %>
        </div>
      </div>
      <%!-- the dates under the chart: the first, the last, and the peak
           day in the accent of its bar. Each has a tick on the baseline
           over the middle of its own bar, so a date points at the day it
           names. The peak's date stays out when it would crowd an end. --%>
      <div class="axis relative h-[31px] text-[12px] text-dim border-t border-faint">
        <i class="axis-tick" style={"left:#{slot_centre(0, @series)}%"} aria-hidden="true"></i>
        <i
          :if={peak_shown?(@series, @max)}
          class="axis-tick peak"
          style={"left:#{slot_centre(peak_index(@series, @max), @series)}%"}
          aria-hidden="true"
        ></i>
        <i
          class="axis-tick"
          style={"left:#{slot_centre(length(@series) - 1, @series)}%"}
          aria-hidden="true"
        ></i>
        <span class="absolute left-0 top-[8px]">{axis_label(List.first(@series).from, @step)}</span>
        <span
          :if={peak_shown?(@series, @max)}
          class="absolute top-[8px] -translate-x-1/2 whitespace-nowrap text-accent font-medium"
          style={"left:#{slot_centre(peak_index(@series, @max), @series)}%"}
        >
          {axis_label(Enum.at(@series, peak_index(@series, @max)).from, @step)}
        </span>
        <span class="absolute right-0 top-[8px]">{axis_label(List.last(@series).to, @step)}</span>
      </div>
    </div>
    """
  end

  # The first bar with the most views: the peak the accent marks.
  defp peak_index(series, max), do: Enum.find_index(series, &(&1.views == max))

  # The peak's date stands under its bar when there is a peak and it is
  # far enough from both ends that the three dates never touch, on a
  # phone's narrow axis too. The last date is right-aligned and wider
  # than the first ("Dec 2026"), so the bound at the end is the tighter.
  defp peak_shown?(series, max) do
    count = length(series)
    index = max > 0 && peak_index(series, max)

    count > 4 and is_integer(index) and index / count > 0.2 and index / count < 0.65
  end

  # Where the middle of a bar stands across the chart, in percent: every
  # bar takes an equal share of the width.
  defp slot_centre(index, series), do: Float.round((index + 0.5) / length(series) * 100, 3)

  # A series in months reaches over a year or more, so its ends carry
  # the year.
  defp axis_label(day, :month), do: Texttile.I18n.format_month(day)
  defp axis_label(day, _step), do: day_label(day)

  defp bar_title(bar) do
    gettext("%{day}: %{views}",
      day: span_label(bar),
      views: ngettext("1 view", "%{count} views", bar.views)
    )
  end

  @doc """
  A span the way a person names it: one day as "18 Aug", a whole month
  as "Aug 2026", anything else as its two ends.
  """
  def span_label(%{from: from, to: to}) do
    cond do
      from == to ->
        day_label(from)

      from == Date.beginning_of_month(from) and to == Date.end_of_month(from) ->
        Texttile.I18n.format_month(from)

      true ->
        gettext("%{from} to %{to}", from: day_label(from), to: day_label(to))
    end
  end

  @doc """
  Where the readers came from, each source with the share it carries.
  A reader who arrived on no link is direct: a bookmark, a typed
  address, a mail program.
  """
  attr :id, :string, required: true
  attr :rows, :list, required: true

  def referrer_table(assigns) do
    ~H"""
    <div class="overflow-x-auto">
      <table id={@id} class="reftab">
        <thead>
          <tr>
            <th class="w-[46%]">{gettext("Source")}</th>
            <th class="w-auto pl-3"><span class="sr">{gettext("Share")}</span></th>
            <th class="text-right num w-[48px]">%</th>
          </tr>
        </thead>
        <tbody>
          <tr :for={row <- @rows}>
            <td>{row.host || gettext("direct")}</td>
            <td class="align-middle pl-3 sm:pl-0">
              <span class="track share"><i style={"width:#{row.share}%"}></i></span>
            </td>
            <td class="text-right num">{row.share}</td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  @doc """
  A count as a person reads it: the thousands grouped the way the blog's
  language writes them, 2,310 in English and 2.310 in German.
  """
  def number(count) do
    separator = pgettext("thousands separator in a number", ",")

    count
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1" <> separator)
    |> String.reverse()
  end

  @doc "A day as the charts write it: 30 Jun."
  defdelegate day_label(day), to: Texttile.I18n, as: :format_short_day

  defp bar_colour(views, max) when views == max and views > 0, do: "bar-peak"
  defp bar_colour(_views, _max), do: "barc"

  defp height(_views, 0), do: 0
  # a day without a view stands at nothing, so the empty days read as
  # the baseline and not as a row of stubs over it
  defp height(0, _max), do: 0
  defp height(views, max), do: max(round(views / max * 100), 1)

  # The top of the scale: round ceiling with headroom for the peak label
  # so the number above the busiest bar never touches the top gridline
  # (134 -> 160 with 80 midpoint; max < 10 stays tight for small counts).
  defp scale_top(max) when max < 10, do: max + rem(max, 2)

  defp scale_top(max) do
    unit = Integer.pow(10, length(Integer.digits(max)) - 1)

    step =
      cond do
        max <= unit * 2 -> max(div(unit, 5), 2)
        max <= unit * 5 -> div(unit, 2)
        true -> unit
      end

    top = div(max + step - 1, step) * step
    if max / top > 0.85, do: top + step, else: top
  end
end
