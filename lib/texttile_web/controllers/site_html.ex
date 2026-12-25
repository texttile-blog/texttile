defmodule TexttileWeb.SiteHTML do
  @moduledoc """
  The reader pages, in the design of the marketing-round-2 example
  blog: the sticky reader header with the site menu, the cards of the
  text list, the serif article column with its square gallery, the tag
  archives, and the footer on the bottom edge of the window.
  """
  use TexttileWeb, :html

  alias Texttile.Articles
  alias Texttile.Articles.Body
  alias Texttile.Articles.Body.Media
  alias Texttile.Articles.Visibility
  alias Texttile.Images

  embed_templates "site_html/*"

  @doc """
  The header every reader page wears: the mark and the site name, then
  the menu the app
  builds out of its pages - Home when a fixed page is the front door,
  Blog for the list, then every published page by publish date. The
  way into the admin area is the foot's, once per page.

  Over it stands `known_strip/1`.
  """
  attr :active, :any, default: nil
  attr :current_scope, :any, default: nil
  attr :known, :boolean, default: false
  attr :home_page, :any, default: nil
  attr :menu_pages, :list, default: []
  attr :edit, :string, default: nil, doc: "the editor of the entry on screen, for the strip"

  attr :live_state, :atom,
    default: nil,
    doc: "for a live entry: `:same` or `:changed` working copy, for the strip"

  def site_head(assigns) do
    assigns =
      assigns
      |> assign(:brand, %{title: site_title(), logo: Texttile.Settings.get(:logo)})

    ~H"""
    <.known_strip
      current_scope={@current_scope}
      known={@known}
      edit={@edit}
      live_state={@live_state}
    />
    <header class="site-head">
      <a class="site-mark" href={~p"/"}>
        <img
          :if={@brand.logo}
          src={Texttile.Images.url(@brand.logo, :original)}
          alt=""
          class="h-[21px] w-auto max-w-[84px] object-contain"
        />
        <Layouts.mark :if={!@brand.logo} size={21} />
        <span class="site-name">{@brand.title}</span>
      </a>
      <nav class="site-nav" aria-label={gettext("Site")}>
        <a :if={@home_page} id="menu-home" href={~p"/"} aria-current={@active == :home && "page"}>
          {gettext("Home")}
        </a>
        <a id="menu-texts" href={~p"/blog"} aria-current={@active == :texts && "page"}>
          {gettext("Blog")}
        </a>
        <a
          :for={page <- @menu_pages}
          id={"menu-page-#{page.id}"}
          href={Articles.public_path(page)}
          aria-current={@active == page.id && "page"}
        >
          {Articles.display_title(page)}
        </a>
      </nav>
    </header>
    """
  end

  # The strip's words for the entry on screen.
  defp working_copy_line(:same), do: gettext("Working copy") <> " · " <> gettext("same as live")

  defp working_copy_line(_), do: gettext("Working copy")

  @doc "Whether the readers of a live entry have the words on screen."
  def live_state(article) do
    cond do
      not Visibility.live?(article) -> nil
      Articles.unpublished_changes?(article) -> :changed
      true -> :same
    end
  end

  @doc """
  The thin dark strip with the way back in, for a browser that has
  signed in here before (`known`) or is signed in now: Sign in, or the
  admin's name and the admin area. A reader never sees it. It stands
  over the header, and over the password gate, where a known browser
  would otherwise have no way in.
  """
  attr :current_scope, :any, default: nil
  attr :known, :boolean, default: false
  attr :edit, :string, default: nil
  attr :live_state, :atom, default: nil

  def known_strip(assigns) do
    ~H"""
    <div
      :if={@current_scope || @known}
      class={["known-strip", @live_state == :changed && "is-changed"]}
      id="known-strip"
    >
      <%!-- on an entry the strip says what is shown: the working copy,
           which every signed-in admin reads instead of the live one,
           and on a live entry whether readers have the same words. One
           strip carries the whole message without a second banner. --%>
      <span
        :if={@current_scope && @edit}
        id={@live_state == :changed && "unpublished"}
        class="ks-msg min-w-0"
      >
        <span :if={@live_state == :changed} class="ks-dot" aria-hidden="true"></span><span
          :if={@live_state == :changed}
          class="ks-state"
        >{gettext("Working copy")}</span><span
          :if={@live_state == :changed}
          class="ks-sub"
        > · {gettext("Unpublished edits")}</span><span
          :if={@live_state != :changed}
          class="ks-state"
        >{working_copy_line(@live_state)}</span><span
          :if={@live_state != :changed}
          class="max-sm:hidden ks-sub"
        >{" · " <>
          gettext("signed in as %{name}", name: Texttile.Accounts.display_name(@current_scope.user))}</span>
      </span>
      <span :if={@current_scope && !@edit} class="truncate">
        {gettext("Signed in as %{name}", name: Texttile.Accounts.display_name(@current_scope.user))}
      </span>
      <span :if={!@current_scope} class="truncate">{site_title()}</span>
      <%!-- on an entry, the way into its editor comes first: the one
           thing a signed-in writer reading it may want next --%>
      <span :if={@current_scope} class="ks-acts flex items-center gap-3.5 sm:gap-5 flex-none">
        <a :if={@edit} id="edit-text" href={@edit} class="ks-edit">
          {gettext("Edit entry")}
        </a>
        <a id="known-strip-go" href={~p"/admin"} class="ks-admin">
          <span>{gettext("Admin")}&nbsp;&rarr;</span>
        </a>
      </span>
      <a :if={!@current_scope} id="known-strip-go" href={~p"/login"}>{gettext("Sign in")}</a>
    </div>
    """
  end

  @doc """
  The ways out of every page: the feed, the way to pass the page on,
  and the door to the admin area. They stand in the band, under the
  blog's own line, so the band ends on a full block instead of a
  stray row of links.

  Share hands the page to the sheet the browser itself opens, on a
  phone and on a Mac. Nothing is loaded for it and no other site hears
  of it. A browser without a sheet has nothing to offer, so there the
  word never appears: it arrives hidden, and `public.js` uncovers it
  where `navigator.share` exists.
  """
  attr :current_scope, :any, default: nil

  def site_foot(assigns) do
    ~H"""
    <ul class="band-out f-foot" id="band-out">
      <li :if={Texttile.Feed.public?()}>
        <a id="foot-feed" href={~p"/feed.xml"}>RSS</a>
      </li>
      <li>
        <button type="button" id="foot-share" hidden>{gettext("Share")}</button>
      </li>
      <li :if={@current_scope}>
        <a id="foot-admin" href={~p"/admin"}>{gettext("Admin area")}</a>
      </li>
      <li :if={!@current_scope}>
        <a id="foot-signin" href={~p"/login"}>{gettext("Sign in")}</a>
      </li>
    </ul>
    """
  end

  @doc """
  The band that ends every reader page: About on the left, Subscribe on
  the right, both in small type on a ground of their own. It stands on
  the header's grid on every page, so the frame never moves.

  It is the second zone of round 3. Everything over it belongs to the
  text - the neighbours, the comments, the form - and everything on it
  belongs to the blog. The change of ground says that before a word of
  it is read, so neither part needs a heading of the size the text
  uses, and the page ends instead of running out.

  The subscribe form wears the comment form's invisible spam filters: a
  stamp of the moment it was drawn, and a honeypot no person ever sees.
  """
  attr :about_html, :any, default: nil
  attr :current_scope, :any, default: nil

  def site_band(assigns) do
    assigns =
      assign(
        assigns,
        :newsletter_token,
        TexttileWeb.HumanCheck.stamp(:newsletter)
      )

    ~H"""
    <section class="foot-band" id="foot-band" aria-label={gettext("About this blog")}>
      <div class="wrap cols">
        <div :if={@about_html} id="about" aria-label={gettext("About")}>
          <p class="f-eyebrow">{gettext("About")}</p>
          <div class="about-md">{Phoenix.HTML.raw(@about_html)}</div>
        </div>
        <%!-- a page that leaves About out (the About page itself) keeps the
             band full with the blog's one line, so Subscribe never stands
             over two empty columns --%>
        <div
          :if={!@about_html}
          id="bandDesc"
        >
          <p class="f-eyebrow">{site_title()}</p>
          <p :if={String.trim(Texttile.Settings.get(:site_description)) != ""}>
            {String.trim(Texttile.Settings.get(:site_description))}
          </p>
        </div>
        <.site_foot current_scope={@current_scope} />
        <div id="subscribe" aria-label={gettext("Subscribe")}>
          <p class="f-eyebrow">{gettext("Subscribe")}</p>
          <p>
            {gettext("New entries by email, nothing else. Unsubscribe in one click.")}
          </p>
          <form
            id="newsletter-form"
            action={~p"/newsletter"}
            method="post"
            class="flex flex-row items-center gap-2 sm:gap-3 mt-4"
          >
            <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
            <input type="hidden" name="t" value={@newsletter_token} />
            <input
              type="text"
              name="url"
              id="nl-hp"
              class="sr"
              tabindex="-1"
              aria-hidden="true"
              autocomplete="off"
            />
            <input
              type="email"
              name="email"
              class="min-w-0 flex-1"
              placeholder="name@example.org"
              aria-label={gettext("Email for new entries")}
              required
            />
            <button class="btn flex-none !text-[15px] sm:!text-[13px]">{gettext("Subscribe")}</button>
          </form>
        </div>
      </div>
    </section>
    """
  end

  @doc """
  The card of the admin area's Texts grid, drawn for a reader. `comments`
  is how many comments stand under the text; the line under the title
  carries it beside the date, so a reader sees where the talking is
  before they open anything.
  """
  attr :article, :any, required: true
  attr :preview, :any, default: nil
  attr :comments, :any, default: nil

  def card(assigns) do
    excerpt = if !assigns.preview, do: tile_excerpt(assigns.article), else: ""
    assigns = assign(assigns, :excerpt, excerpt)

    ~H"""
    <article class={["card-wrap", if(@preview, do: "has-photo", else: "is-text")]}>
      <a class="card" id={"text-#{@article.id}"} href={Articles.public_path(@article)}>
        <span :if={@preview} class="cimg">
          <img src={Images.url(@preview, :card)} alt="" loading="lazy" />
        </span>
        <span :if={!@preview && @excerpt != ""} class="cimg empty">
          <span class={["cx", String.length(@excerpt) < 120 && "short"]}>{@excerpt}</span>
        </span>
        <span :if={!@preview && @excerpt == ""} class="cimg blank" aria-hidden="true">
          <TexttileWeb.Layouts.mark size={26} ink="var(--tt-faint)" />
        </span>
        <span class="ct">{Articles.display_title(@article)}</span>
      </a>
      <p class="cm num">
        <span class="cm-date">{format_date(@article.publish_date)}</span>
        <span :if={Articles.author_name(@article)} class="by" phx-no-format>{Articles.author_name(@article)}</span>
        <span :if={comment_count(@comments)} class="cm-c" phx-no-format><a
            href={Articles.public_path(@article) <> "#comments"}
            class="clink"
          >{comment_count(@comments)}</a></span>
      </p>
    </article>
    """
  end

  @doc """
  The body of a text as HTML. Inline pictures leave the original file
  alone and travel as a rendition sized for the reading column - 1320,
  which is the 660px measure on a dense screen - never the full file.

  Each of them stands in a link to the original, so a crawler finds the
  file as it came; the script turns that link into the lightbox, which
  shows the reader size named in `data-full`.

  A video reference becomes a player that fetches nothing until the
  reader presses play: the poster is a picture, the film waits. While
  ffmpeg is still converting, the file stands there as a plain link,
  so the text loses nothing in the meantime.
  """
  def body_html(article) do
    article.body
    |> Body.to_html(&draw_media/1)
    |> Phoenix.HTML.raw()
  end

  # A picture stands in a link to the original, and the script turns
  # that link into the lightbox, which picks from the sizes offered.
  defp draw_media(%Media{video?: false} = media) do
    ~s(<a class="bodypic" href="#{Images.url(media.path, :original)}" data-full="#{Images.url(media.path, :max)}" data-srcset="#{Images.srcset(media.path)}">) <>
      Media.picture(media, Images.url(media.path, :reading)) <>
      ~s(</a>)
  end

  # While ffmpeg is still converting, the file stands there as a plain
  # link, so the text loses nothing in the meantime.
  defp draw_media(%Media{playback: nil} = media) do
    ~s(<a class="videofile" href="#{Images.url(media.path, :original)}">#{media.label}</a>)
  end

  defp draw_media(%Media{playback: play}) do
    ~s(<video class="bodyvid" controls playsinline preload="none") <>
      ~s( poster="#{Images.url(play.poster, :reading)}") <>
      size_attributes(play) <>
      ~s( src="#{Images.url(play.mp4, :original)}"></video>)
  end

  # The size the browser keeps free before the poster arrives, so the
  # words below do not jump when it does.
  defp size_attributes(%{width: width, height: height})
       when is_integer(width) and is_integer(height) do
    ~s( width="#{width}" height="#{height}")
  end

  defp size_attributes(_play), do: ""

  @doc """
  Whether a text shows a picture at all: a gallery tile, or one in the
  words. The lightbox shell is only drawn where something can open it.
  A video plays where it stands and needs no lightbox of its own.
  """
  def pictures?(article, gallery) do
    gallery != [] or
      Enum.any?(Body.refs(article.body), fn ref ->
        ref.kind == :done and String.starts_with?(to_string(ref.url), "/uploads/") and
          not Texttile.Videos.video?(ref.url)
      end)
  end

  @doc """
  How wide the pictures under a text stand.

  Three or fewer are not a gallery. They belong to the text, so they
  keep the reading column: one fills it, two halve it, three third it.
  The wide grid, which leaves the column on both sides, begins at four:
  that is where a block of tiles reads as a set of its own.
  """
  def gallery_wrap(gallery) when length(gallery) < 4, do: "wrap narrow"
  def gallery_wrap(_gallery), do: "wrap"

  @doc """
  The shape of the tile grid, see `gallery_wrap/1`.

  Four and more stand three to a row on a wide screen and two to a row
  on a phone. The count decides the rows, so no tile stands alone beside
  an empty space: `gal-r1` and `gal-r2` name what is left over after the
  rows of three (the first tiles then share rows of two), and `gal-odd`
  lets the first tile take the whole width of a phone.
  """
  def gallery_shape(gallery) when length(gallery) < 4, do: "gal-#{length(gallery)}"

  def gallery_shape(gallery) do
    count = length(gallery)

    [
      "gal-many",
      rem(count, 3) != 0 && "gal-r#{rem(count, 3)}",
      rem(count, 2) == 1 && "gal-odd"
    ]
    |> Enum.filter(& &1)
    |> Enum.join(" ")
  end

  @doc "Which use a tile fetches its picture at: a picture alone fills the column."
  def gallery_size([_one]), do: :reading
  def gallery_size(_gallery), do: :card

  @doc """
  The size one tile of the grid fetches, by its place: a tile that takes
  a whole row on a phone or half a row on a desk (see `gallery_shape/1`)
  is two or three times a card wide, so it comes at the reading size and
  stays sharp. Every other tile is a card.
  """
  def gallery_size(gallery, index) do
    count = length(gallery)

    wide? =
      count >= 4 and
        ((rem(count, 2) == 1 and index == 0) or
           (rem(count, 3) == 1 and index < 4) or
           (rem(count, 3) == 2 and index < 2))

    if wide?, do: :reading, else: gallery_size(gallery)
  end

  @doc """
  The heading over the reader's list: the site description from
  Settings, which is the blog's own opening line, or the plain name of
  the list when there is none.
  """
  def list_heading do
    case String.trim(Texttile.Settings.get(:site_description)) do
      "" -> gettext("Entries")
      description -> description
    end
  end

  @doc "A date the way the example blog writes one: 2 July 2026."
  defdelegate format_date(date), to: Texttile.I18n

  @doc "The lead line of a card, see `Texttile.Articles.lead/1`."
  defdelegate lead(article, max \\ 160), to: Articles

  # Square text-only tile excerpt: prefer ending on a complete sentence when one
  # fits comfortably inside the tile, and never leave a dangling article/preposition
  # before an ellipsis.
  defp tile_excerpt(article) do
    raw = lead(article, 180)
    trimmed = raw |> String.trim_trailing("...") |> String.trim_trailing("…")

    if raw == trimmed do
      raw
    else
      case Regex.scan(~r/[.!?](?:\s|$)/, trimmed, return: :index) do
        matches when matches != [] ->
          [{pos, _len} | _] = List.last(matches)

          if pos >= div(byte_size(trimmed), 2) do
            binary_part(trimmed, 0, pos + 1)
          else
            clean_clause(trimmed)
          end

        _ ->
          clean_clause(trimmed)
      end
    end
  end

  defp clean_clause(text) do
    dangling = ~w(a an the on in to of for with and or but by at from as into)

    cleaned =
      text
      |> String.split()
      |> Enum.reverse()
      |> Enum.drop_while(&(String.downcase(String.trim_trailing(&1, ",;:")) in dangling))
      |> Enum.reverse()
      |> Enum.join(" ")
      |> String.trim_trailing(",")
      |> String.trim_trailing(";")
      |> String.trim_trailing(":")

    if cleaned == "", do: text <> "…", else: cleaned <> "…"
  end

  @doc """
  Why the list is shorter than the blog: the term, the year, the month,
  in one sentence under the heading. Only called while one of them is
  set.
  """
  def narrowed(q, year, month) do
    period =
      cond do
        month -> gettext("%{month} %{year}", month: Texttile.I18n.month_name(month), year: year)
        year -> to_string(year)
        true -> nil
      end

    case {q, period} do
      {"", period} -> gettext("Entries from %{period}.", period: period)
      {q, nil} -> gettext("Entries matching “%{q}”.", q: q)
      {q, period} -> gettext("Entries matching “%{q}” from %{period}.", q: q, period: period)
    end
  end

  @doc "The heading of the comments block: the count while there is one."
  def comment_heading(0), do: gettext("Comments")
  def comment_heading(n), do: ngettext("1 comment", "%{count} comments", n)

  @doc """
  What a card says about the talking under a text, or nil while nobody
  has said anything: a text without comments carries no zero.
  """
  def comment_count(nil), do: nil
  def comment_count(0), do: nil
  def comment_count(n), do: ngettext("1 comment", "%{count} comments", n)

  @doc """
  The day a comment arrived, the way the example blog writes it: bare
  within the year, with the year once it is another one. The server
  knows no time zone, so the hour is left to `public.js`, which writes
  the whole moment again in the reader's own zone.
  """
  def comment_when(%DateTime{} = at) do
    date = DateTime.to_date(at)

    if date.year == Date.utc_today().year do
      Texttile.I18n.format_day_and_month(date)
    else
      format_date(date)
    end
  end

  @doc """
  Where the name over a comment leads, or `nil` when it leads nowhere:
  the website its author gave, and this blog itself when one of its own
  wrote the comment signed in. Nothing of that is stored on the
  comment, so the link follows the site wherever it moves.
  """
  def comment_website(%{website: website}) when is_binary(website), do: website
  def comment_website(%{user_id: user_id}) when not is_nil(user_id), do: ~p"/"
  def comment_website(_comment), do: nil

  defdelegate site_title, to: Texttile.Settings
end
