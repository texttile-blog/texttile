defmodule TexttileWeb.SettingsLive do
  @moduledoc """
  Settings: what may change while you live with the site, and the
  accounts of everybody who runs it. Nothing here has a Save button:
  every change applies the moment you make it, a toast answers it, and
  the Last-saved stamp keeps itself current. Ported from the round-13
  prototype.
  """
  use TexttileWeb, :live_view

  alias Texttile.Accounts
  alias Texttile.Articles
  alias Texttile.Images
  alias Texttile.Markdown
  alias Texttile.Newsletter
  alias Texttile.Settings
  alias Texttile.Settings.Theme
  alias Texttile.Uploads

  @note_ms 4600

  # The keys a form on this screen may write. The file-backed keys go
  # through Texttile.Uploads, never through a form.
  # about_markdown is not among them: it comes from the editor hook,
  # under its own name, and never through a form.
  @editable ~w(site_title site_description language front_page
               posts_per_page theme_css site_visibility site_password
               comments_require_confirmation notify_on_comment
               image_max_edge video_max_edge max_upload_mb
               backup_enabled backup_allowed_ips)

  def mount(_params, _session, socket) do
    if connected?(socket) do
      Settings.subscribe()
      Accounts.subscribe_users()
    end

    socket =
      socket
      |> assign(:page_title, gettext("Settings"))
      |> assign(:errors, %{})
      |> assign(:confirm_delete, nil)
      |> assign(:confirm_token, false)
      |> assign(:confirm_theme, false)
      # The one moment the backup token exists in the clear: from the
      # click that made it to the next thing this screen does.
      |> assign(:backup_token, nil)
      # What the invitation of the next admin did, until the screen
      # does something else.
      |> assign(:invite_note, nil)
      |> assign(:invite_sent, false)
      |> assign(:invite_email, "")
      |> assign(:invite_form, to_form(%{}, as: :user))
      |> allow_upload(:logo,
        accept: ~w(.svg .png .jpg .jpeg .webp),
        max_entries: 1,
        max_file_size: 10_000_000,
        auto_upload: true,
        progress: &handle_upload/3
      )
      |> allow_upload(:favicon,
        accept: ~w(.svg .png .jpg .jpeg .webp),
        max_entries: 1,
        max_file_size: 10_000_000,
        auto_upload: true,
        progress: &handle_upload/3
      )
      |> refresh_settings()
      # a theme stored before the contract may still carry such names
      |> then(&assign(&1, :theme_ignored, Theme.ignored(&1.assigns.settings.theme_css)))
      |> refresh_users()
      |> refresh_storage()
      |> mark_saved(nil)

    {:ok, socket}
  end

  ## Settings that save on change

  def handle_event("save_setting", %{"_target" => ["settings", key]} = params, socket)
      when key in @editable do
    key_atom = String.to_existing_atom(key)
    value = get_in(params, ["settings", key])

    case Settings.put(key_atom, value) do
      {:ok, value} ->
        socket =
          socket
          |> assign(:errors, Map.delete(socket.assigns.errors, key_atom))
          |> refresh_settings()
          |> theme_ignored(key_atom, get_in(params, ["settings", key]))
          # The storage report is not refreshed here: the broadcast
          # this save sends comes back to this tab as well, and
          # handle_info decides there whether the report has to be
          # read again.
          |> mark_saved(saved_note(key_atom, value))

        # A saved theme is worn at once: the browser refetches the sheet.
        socket =
          if key_atom == :theme_css do
            push_event(socket, "theme_saved", %{})
          else
            socket
          end

        # A new language needs the whole page again, not a live step.
        # The shell around this view carries the language too - the
        # lang attribute, and the words the hooks say - and only a
        # fresh request draws that shell. Every other open tab changes
        # over on its next full page.
        if key_atom == :language do
          {:noreply, redirect(socket, to: ~p"/admin/settings")}
        else
          {:noreply, socket}
        end

      {:error, message} ->
        {:noreply, assign(socket, :errors, Map.put(socket.assigns.errors, key_atom, message))}
    end
  end

  # The front-page select speaks under its own name (see the template);
  # it writes the same setting.
  def handle_event(
        "save_setting",
        %{"_target" => ["settings", "front_page_choice"]} = params,
        socket
      ) do
    handle_event(
      "save_setting",
      %{
        "_target" => ["settings", "front_page"],
        "settings" => %{"front_page" => get_in(params, ["settings", "front_page_choice"])}
      },
      socket
    )
  end

  def handle_event("save_setting", _params, socket), do: {:noreply, socket}

  # The About field is the entry editor with the pictures taken out, so
  # its changes arrive under a name of their own instead of through a
  # form. The field owns its own DOM (phx-update="ignore"), so nothing
  # is written back into it and the caret stays where it was.
  def handle_event("about_changed", %{"text" => text}, socket) do
    {:ok, _} = Settings.put(:about_markdown, text)

    {:noreply,
     socket
     |> assign(:settings, Settings.all())
     |> assign(:about_html, Markdown.to_html(text))
     |> mark_saved(nil)}
  end

  ## Logo and favicon

  def handle_event("validate_upload", _params, socket), do: {:noreply, socket}

  def handle_event("reset_mark", %{"mark" => mark}, socket) when mark in ~w(logo favicon) do
    :ok = Uploads.reset_site_mark(String.to_existing_atom(mark))

    {:noreply,
     socket
     |> refresh_settings()
     |> mark_saved(gettext("The %{mark} is the Texttile mark again", mark: mark))}
  end

  ## Theme

  # A stored theme may be hours of work, and the reset keeps no copy of
  # it, so it asks first.
  def handle_event("ask_reset_theme", _params, socket) do
    {:noreply, assign(socket, :confirm_theme, true)}
  end

  # Back to the iris default: the stored sheet goes, and the field shows
  # the default again on the next render.
  def handle_event("reset_theme", _params, socket) do
    {:ok, _} = Settings.put(:theme_css, "")

    {:noreply,
     socket
     |> assign(:confirm_theme, false)
     |> refresh_settings()
     |> assign(:theme_ignored, [])
     |> push_event("theme_saved", %{})
     |> mark_saved(gettext("The theme is the iris default again"))}
  end

  ## Users

  # The one way a new admin comes into being here: an address, and the
  # link that goes to it. The proof of who somebody is stays in their
  # inbox, so nothing is handed over by hand and there is no name to
  # guess.
  def handle_event("invite", %{"user" => %{"email" => email}}, socket) do
    {:noreply, invited(socket, Accounts.invite(email, link_opts()), email)}
  end

  # The mail did not arrive, or the week ran out. The same link again,
  # and the earlier one stops working.
  def handle_event("invite_again", %{"id" => id}, socket) do
    user = Accounts.get_user(id)

    # A row the other admin deleted a moment ago is still on this
    # screen: sending its link again would make a new account for an
    # address that was just revoked.
    if is_nil(user) or Accounts.deleted?(user) do
      {:noreply, refresh_users(socket)}
    else
      {:noreply, invited(socket, Accounts.invite(user.email, link_opts()))}
    end
  end

  def handle_event("ask_delete", %{"id" => id}, socket) do
    user = Accounts.get_user(id)

    if is_nil(user) or Accounts.deleted?(user) or
         delete_block(user, socket.assigns.users, socket.assigns.current_scope.user) do
      {:noreply, refresh_users(socket)}
    else
      {:noreply, assign(socket, :confirm_delete, user)}
    end
  end

  # One way out of every question this screen can ask.
  def handle_event("cancel_delete", _params, socket) do
    {:noreply,
     socket
     |> assign(:confirm_delete, nil)
     |> assign(:confirm_token, false)
     |> assign(:confirm_theme, false)}
  end

  def handle_event("delete_user", _params, socket) do
    # nil on a double click: the first click already closed the dialog
    case socket.assigns.confirm_delete do
      nil ->
        {:noreply, socket}

      user ->
        me = socket.assigns.current_scope.user

        # Every open session of the account is told to disconnect before
        # its rows go, exactly like a password change does it.
        sessions = Accounts.list_sessions(user)

        case Accounts.delete_user(user, by: me) do
          {:ok, _} ->
            Enum.each(
              sessions,
              &TexttileWeb.Endpoint.broadcast(
                TexttileWeb.UserAuth.user_session_topic(&1.token_hash),
                "disconnect",
                %{}
              )
            )

            {:noreply,
             socket
             |> assign(:confirm_delete, nil)
             |> refresh_users()
             |> mark_saved(
               gettext("The account of %{name} is deleted", name: Accounts.display_name(user))
             )}

          {:error, _reason} ->
            # :gone, :last or :yourself: the world moved; show it as it is
            {:noreply, socket |> assign(:confirm_delete, nil) |> refresh_users()}
        end
    end
  end

  ## Storage

  def handle_event("clear_cache", _params, socket) do
    :ok = Images.clear_cache()

    {:noreply,
     socket
     |> refresh_storage()
     |> mark_saved(gettext("Image cache cleared · variants regenerate on demand"))}
  end

  ## Backup

  # The first token of an installation opens nothing that was open
  # before, so it needs no question. Every later one takes the token a
  # backup machine is using out of service, which is why that one asks.
  def handle_event("make_backup_token", _params, socket) do
    {:noreply, shown_token(socket)}
  end

  # The word on the screen goes with the question: from the moment you
  # ask to replace it, the one standing there is the one you are about
  # to take out of service.
  def handle_event("ask_replace_token", _params, socket) do
    {:noreply, socket |> assign(:confirm_token, true) |> assign(:backup_token, nil)}
  end

  def handle_event("replace_backup_token", _params, socket) do
    {:noreply, socket |> assign(:confirm_token, false) |> shown_token()}
  end

  defp shown_token(socket) do
    {:ok, token} = Texttile.Backup.generate_token()

    socket
    |> assign(:backup_token, token)
    |> refresh_settings()
    |> mark_saved(gettext("A backup token is in service · copy it now, it is shown once"))
  end

  ## Somebody else changed something

  # This arrives for a change anybody made, this tab included:
  # Settings.put broadcasts to every subscriber and does not leave the
  # sender out. The storage report walks the whole uploads tree and
  # forks df, so it is read again only for the one setting that moves
  # files. Without that test it ran on every keystroke pause of every
  # field on the screen.
  def handle_info({:setting_changed, key, _value}, socket) do
    socket = refresh_settings(socket)
    {:noreply, if(key == :image_max_edge, do: refresh_storage(socket), else: socket)}
  end

  def handle_info(:users_changed, socket) do
    socket = refresh_users(socket)

    # An open confirm dialog for an account that no longer exists (or
    # whose facts changed) must not act on a stale struct.
    socket =
      case socket.assigns.confirm_delete do
        nil -> socket
        user -> assign(socket, :confirm_delete, Accounts.get_user(user.id))
      end

    {:noreply, socket}
  end

  # The rest of the admin topic: a body, a version, a log. This screen
  # shows none of them.
  def handle_info({_message, _what}, socket), do: {:noreply, socket}

  ## Uploads arrive through here (auto_upload progress)

  defp handle_upload(mark, entry, socket) do
    if entry.done? do
      result =
        consume_uploaded_entry(socket, entry, fn %{path: path} ->
          {:ok, Uploads.put_site_mark(mark, path, entry.client_name)}
        end)

      case result do
        {:ok, _stored} ->
          {:noreply,
           socket
           |> refresh_settings()
           |> mark_saved(
             gettext("%{mark} uploaded · %{file}",
               mark: mark_label(mark),
               file: entry.client_name
             )
           )}

        {:error, message} ->
          {:noreply, mark_saved(socket, gettext("Not stored · %{message}", message: message))}
      end
    else
      {:noreply, socket}
    end
  end

  defp mark_label(:logo), do: gettext("Logo")
  defp mark_label(:favicon), do: gettext("Favicon")

  defp refresh_settings(socket) do
    settings = Settings.all()

    form =
      to_form(
        %{
          "site_title" => settings.site_title,
          "site_description" => settings.site_description,
          "language" => settings.language,
          "theme_css" => shown_theme_css(settings.theme_css),
          "image_max_edge" => Integer.to_string(settings.image_max_edge),
          "video_max_edge" => Integer.to_string(settings.video_max_edge)
        },
        as: :settings
      )

    socket
    |> assign(:settings, settings)
    |> assign(:settings_form, form)
    |> assign(:about_html, Markdown.to_html(settings.about_markdown))
    |> assign(:pages, Articles.list_pages())
    |> assign(:backup_access, Texttile.Backup.last_access())
  end

  defp token_state(""), do: gettext("No token yet, so nothing is served.")
  defp token_state(_hash), do: gettext("A token is in service, kept as a hash.")

  defp last_access_line(nil), do: gettext("Nothing has been fetched yet")

  defp last_access_line(%{at: at, ip: ip}) do
    gettext("%{when} from %{ip}", when: Texttile.I18n.format_moment(at), ip: ip)
  end

  # The stored choice, only while it still names a published page. A
  # page that disappeared makes the site serve the list again, and the
  # screen says the same instead of claiming another page.
  defp resolved_front_page(settings, pages) do
    with "page:" <> id <- settings.front_page,
         {id, ""} <- Integer.parse(id) do
      Enum.find(pages, &(&1.id == id))
    else
      _ -> nil
    end
  end

  # The page the fixed-front-page radio stands for when clicked: the
  # resolved choice, otherwise the first published page.
  defp fixed_front_page(settings, pages) do
    resolved_front_page(settings, pages) || List.first(pages)
  end

  # The textarea shows every token: the default sheet with the stored
  # values in their place.
  defp shown_theme_css(stored), do: Theme.merged(stored)

  # What the last theme written here declared that a theme cannot set.
  # It is not stored, so the note goes with the next save.
  defp theme_ignored(socket, :theme_css, raw),
    do: assign(socket, :theme_ignored, Theme.ignored(raw))

  defp theme_ignored(socket, _key, _raw), do: socket

  # Where the mailed link points, and which site it says it is from.
  defp link_opts do
    [site: TexttileWeb.Endpoint.host(), link_url: &url(~p"/link/#{&1}")]
  end

  # What the screen says after an invitation. The account stands even
  # when the mail did not leave, so that answer offers the way on
  # instead of leaving a half-made account unexplained.
  defp invited(socket, result, typed \\ "") do
    note =
      case result do
        {:ok, user} ->
          gettext("The link is on its way to %{email}.", email: user.email)

        {:error, :exists} ->
          gettext("This address has an account already. It is in the list.")

        {:error, {:mail, _reason}} ->
          gettext(
            "The mail did not leave this server. The account is there and waiting: check the mail settings, then send the link again."
          )

        {:error, _changeset} ->
          gettext("That is not an email address.")
      end

    # The field is emptied by the invitation that worked and keeps what
    # was typed by the one that did not, so a typo is corrected instead
    # of typed again.
    sent? = match?({:ok, _}, result)
    kept = if sent?, do: "", else: typed

    socket
    |> assign(:invite_note, note)
    |> assign(:invite_sent, sent?)
    |> assign(:invite_email, kept)
    |> assign(:invite_form, to_form(%{}, as: :user))
    |> refresh_users()
  end

  # :online_ids belongs to Admin: assigned on mount, refreshed on every
  # presence diff, so the "here now" marks stay current on their own.
  defp refresh_users(socket) do
    assign(socket, :users, Accounts.list_users())
  end

  # The sizes the select offers. Both grids are rows of cards, and the
  # window decides whether a row holds two, three or four of them, so
  # every size here divides by all three: a page ends with a full row
  # at any width, instead of leaving one card alone at the bottom.
  #
  # A value that came from somewhere else - an older version of this
  # screen, or a hand-written row - stands in the row too, in its
  # place, so opening Settings never silently changes what the blog
  # does.
  @page_sizes [12, 24, 36, 48, 96, 192]

  defp page_sizes(current) do
    if current in @page_sizes, do: @page_sizes, else: Enum.sort([current | @page_sizes])
  end

  defp refresh_storage(socket) do
    db_path = Texttile.Repo.config()[:database]

    db_bytes =
      case File.stat(db_path) do
        {:ok, stat} -> stat.size
        {:error, _} -> 0
      end

    usage = Uploads.usage()
    free = Uploads.free_bytes()

    socket
    |> assign(:uploads_root, Uploads.root())
    |> assign(:db_path, db_path)
    |> assign(:db_size, human_size(db_bytes))
    |> assign(:usage, usage)
    |> assign(:usage_files, Enum.sum_by(usage, & &1.files) + 1)
    |> assign(:usage_size, human_size(Enum.sum_by(usage, & &1.bytes) + db_bytes))
    |> assign(:free_size, free && human_size(free))
  end

  # What each folder of the uploads root is for. The layout itself is
  # documented on Texttile.Uploads; this is the one line beside a count.
  defp dir_note("images"), do: gettext("every picture as it came")
  defp dir_note("videos"), do: gettext("every video and its MP4 copy")
  defp dir_note("site"), do: gettext("the logo and the favicon")
  defp dir_note("cache"), do: gettext("display sizes, disposable")
  defp dir_note(_dir), do: ""

  defp saved_note(:comments_require_confirmation, true),
    do: gettext("Readers confirm their email · new comments wait for the link")

  defp saved_note(:comments_require_confirmation, false),
    do: gettext("Comments appear at once · no confirmation asked")

  defp saved_note(:notify_on_comment, true),
    do: gettext("Every new comment travels to everybody with an account here")

  defp saved_note(:notify_on_comment, false), do: gettext("No mail goes out for a comment")

  # The gate only locks with a password in it, so the note tells the
  # truth for both states instead of announcing a protection that is
  # not there yet.
  defp saved_note(:site_visibility, "protected") do
    if Settings.get(:site_password) == "" do
      gettext("Protected once the blog password below is set")
    else
      gettext("The blog waits behind the password now")
    end
  end

  defp saved_note(:site_visibility, "public"), do: gettext("The blog is open to everyone")

  defp saved_note(:site_password, ""), do: gettext("Without a password nothing is protected")

  # A new word is often meant to shut somebody out, and the next text
  # mails it to everybody on the list. This is the moment to say so;
  # the list itself is one click away, under Newsletter.
  defp saved_note(:site_password, _word) do
    count = Newsletter.confirmed_count()

    if Settings.get(:site_visibility) == "protected" and count > 0 do
      ngettext(
        "Saved · the next entry mails the new word to 1 subscriber",
        "Saved · the next entry mails the new word to %{count} subscribers",
        count
      )
    end
  end

  defp saved_note(_key, _value), do: nil

  defp mark_saved(socket, note) do
    now = System.system_time(:millisecond)

    socket
    |> assign(:saved_at, now)
    |> assign(:saved_note, note)
    |> assign(:saved_note_until, if(note, do: now + @note_ms))
  end

  # The rules live in Accounts.delete_user_block/3; this screen only
  # puts them into words.
  defp delete_block(user, users, me) do
    case Accounts.delete_user_block(user, me, length(users)) do
      :last -> gettext("The only account left: deleting it would leave nobody who can sign in.")
      :yourself -> nil
      nil -> nil
    end
  end

  defp user_meta(user) do
    state = if Accounts.pending?(user), do: gettext("invited · waiting for its first password")

    [user.email, state]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  defp comments_note(true) do
    gettext("A comment stays hidden until its reader confirms the email address.")
  end

  defp comments_note(false) do
    gettext("Comments appear at once. Spam is filtered either way.")
  end

  defp notify_note(true) do
    gettext("One mail per new comment, to every admin. The reader's address is never in it.")
  end

  defp notify_note(false) do
    gettext(
      "No mail goes out for a comment. New comments stand on the Comments screen and in the entry they belong to."
    )
  end

  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      waiting={@waiting_comments}
      current_scope={@current_scope}
      crumb={gettext("Settings")}
      active="settings"
      others={@others}
    >
      <:bar>
        <Layouts.view_site />
      </:bar>
      <div class="admin-col setgrid">
        <div class="set-head">
          <div class="flex items-baseline gap-3.5">
            <h1 class="page-h">{gettext("Settings")}</h1>
            <span
              class="saved num inline-flex items-center whitespace-nowrap flex-none !text-[13px] !m-0 !p-0 !border-0"
              id="savedSettings"
              phx-hook="SavedTicker"
              data-at={@saved_at}
              data-note={@saved_note}
              data-note-until={@saved_note_until}
              data-saved-label={gettext("Autosaved")}
            >
              {gettext("Autosaved")}
            </span>
          </div>
        </div>

        <%!-- Sticky section switcher + autosave status on phones/tablets; sticky sidebar rail on desktop. --%>
        <nav class="setnav" id="setNav" phx-hook=".SetNav" aria-label={gettext("Sections")}>
          <div class="setnav-mobile lg:hidden flex items-center justify-between gap-2.5 w-full">
            <label for="setPick" class="setnav-lab">{gettext("Section")}</label>
            <select
              id="setPick"
              class="setpick flex-1 min-w-0"
              aria-label={gettext("Jump to section")}
            >
              <option :for={{id, label} <- sections()} value={id}>{label}</option>
            </select>
          </div>
          <a
            :for={{id, label} <- sections()}
            href={"#" <> id}
            class={id == "set-install" && "setnav-gap"}
          >
            {label}
          </a>
        </nav>
        <script :type={Phoenix.LiveView.ColocatedHook} name=".SetNav">
          export default {
            mounted() {
              const links = [...this.el.querySelectorAll("a")]
              const pick = this.el.querySelector("select")
              const panel = document.getElementById("installationPanel")
              const heads = links.map(a => document.getElementById(a.hash.slice(1))).filter(Boolean)
              const mark = id => {
                links.forEach(a => a.hash === "#" + id ? a.setAttribute("aria-current", "true") : a.removeAttribute("aria-current"))
                if (pick) pick.value = id
              }
              const jumpTo = id => {
                if (panel && id === "set-install") panel.open = true
                const target = document.getElementById(id)
                if (target) target.scrollIntoView()
              }
              links.forEach(a => {
                a.addEventListener("click", (e) => {
                  const id = a.hash.slice(1)
                  if (panel && id === "set-install" && !panel.open) {
                    e.preventDefault()
                    panel.open = true
                    requestAnimationFrame(() => document.getElementById(id)?.scrollIntoView())
                  }
                })
              })
              this.onScroll = () => {
                const beside = matchMedia("(min-width: 1000px)").matches
                const top = beside ? 52 : this.el.getBoundingClientRect().bottom
                const line = beside ? Math.max(top + 120, innerHeight * 0.3) : top + 24
                let now = heads[0]
                if (heads[0] && heads[0].getBoundingClientRect().top < top + 8)
                  for (const head of heads) {
                    if (head.getBoundingClientRect().top < line) now = head
                  }
                const atEnd = beside && scrollY > 0 && innerHeight + scrollY >= document.documentElement.scrollHeight - 2
                if (atEnd) now = heads[heads.length - 1]
                if (now) mark(now.id)
              }
              if (pick) pick.addEventListener("change", () => jumpTo(pick.value))
              addEventListener("scroll", this.onScroll, {passive: true})
              this.onScroll()
            },
            updated() { this.onScroll() },
            destroyed() { removeEventListener("scroll", this.onScroll) }
          }
        </script>

        <div class="setbody">
          <.section id="set-site">{gettext("Site")}</.section>
          <%!-- three fields somebody fills in on their first visit here,
             so all three look like fields and not like values --%>
          <.form for={@settings_form} id="site-form" phx-change="save_setting">
            <div class="drow">
              <label class="lab" for="setting-site_title">{gettext("Site title")}</label>
              <span class="val">
                <input
                  type="text"
                  id="setting-site_title"
                  name="settings[site_title]"
                  value={@settings_form[:site_title].value}
                  phx-debounce="300"
                />
              </span>
            </div>
            <div class="drow">
              <label class="lab" for="setting-site_description">{gettext("Description")}</label>
              <span class="val">
                <%!-- a sentence, not a word: the field grows to show all of
                   it, so the line the readers get can be read back whole --%>
                <textarea
                  id="setting-site_description"
                  name="settings[site_description]"
                  rows="2"
                  phx-debounce="300"
                  class="grow-line"
                >{@settings_form[:site_description].value}</textarea>
              </span>
            </div>
            <div class="drow">
              <label class="lab" for="setting-language">{gettext("Language")}</label>
              <span class="val">
                <%!-- every language carries the name it calls itself, so
                   the row reads for somebody who cannot read the one
                   the blog is set to right now --%>
                <select id="setting-language" name="settings[language]">
                  <option
                    :for={{code, name} <- Texttile.I18n.languages()}
                    value={code}
                    selected={@settings.language == code}
                  >
                    {name}
                  </option>
                </select>
                <div class="hint">
                  {gettext(
                    "Used for the site, this admin area, dates and mails. Your own writing stays as it is."
                  )}
                </div>
              </span>
            </div>
          </.form>

          <%!-- the two marks of the site share a row on a desk: each is a
               picture and a button, far narrower than the column --%>
          <div class="mark-pair">
            <div class="drow" id="logoRow">
              <span class="lab">{gettext("Logo")}</span>
              <span class="val">
                <div class="flex items-center gap-3">
                  <span
                    class="w-[40px] h-[40px] flex-none grid place-items-center bg-paper border border-rule rounded"
                    id="prev-logo"
                  >
                    <img
                      :if={@settings.logo}
                      src={Images.url(@settings.logo, :original)}
                      alt=""
                      class="max-w-[28px] max-h-[28px]"
                    />
                    <Layouts.mark :if={!@settings.logo} size={20} ink="var(--tt-ink)" />
                  </span>
                  <form id="logo-form" phx-change="validate_upload">
                    <label class="btn !h-[40px] cursor-pointer relative overflow-hidden">
                      {gettext("Upload")}
                      <.live_file_input
                        upload={@uploads.logo}
                        class="absolute inset-0 w-full h-full opacity-0 cursor-pointer"
                        aria-label={gettext("Upload a logo")}
                      />
                    </label>
                  </form>
                  <button
                    :if={@settings.logo}
                    class="link text-[13.5px]"
                    id="reset-logo"
                    phx-click="reset_mark"
                    phx-value-mark="logo"
                  >
                    {gettext("Use default")}
                  </button>
                </div>
                <div class="hint">
                  <span id="name-logo">{@settings.logo_name || gettext("Default: the Texttile mark")}</span>. {gettext(
                    "SVG, PNG, JPG or WebP."
                  )}
                </div>
              </span>
            </div>
            <div class="drow">
              <span class="lab">{gettext("Favicon")}</span>
              <span class="val">
                <div class="flex items-center gap-3">
                  <span
                    class="w-[40px] h-[40px] flex-none grid place-items-center bg-paper border border-rule rounded"
                    id="prev-favicon"
                  >
                    <img
                      :if={@settings.favicon}
                      src={Images.url(@settings.favicon, :original)}
                      alt=""
                      class="max-w-[28px] max-h-[28px]"
                    />
                    <Layouts.mark :if={!@settings.favicon} size={16} ink="var(--tt-ink)" />
                  </span>
                  <form id="favicon-form" phx-change="validate_upload">
                    <label class="btn !h-[40px] cursor-pointer relative overflow-hidden">
                      {gettext("Upload")}
                      <.live_file_input
                        upload={@uploads.favicon}
                        class="absolute inset-0 w-full h-full opacity-0 cursor-pointer"
                        aria-label={gettext("Upload a favicon")}
                      />
                    </label>
                  </form>
                  <button
                    :if={@settings.favicon}
                    class="link text-[13.5px]"
                    id="reset-favicon"
                    phx-click="reset_mark"
                    phx-value-mark="favicon"
                  >
                    {gettext("Use default")}
                  </button>
                </div>
                <div class="hint">
                  <span :if={@settings.favicon_name} id="name-favicon">{@settings.favicon_name}.</span> {gettext(
                    "A square picture for the browser tab. SVG or PNG."
                  )}
                </div>
              </span>
            </div>
          </div>

          <div class="set-h-row" id="set-about">
            <h2 class="set-h !m-0 !p-0 !border-0">{gettext("About this blog")}</h2>
            <button
              type="button"
              class="link text-[13px] font-medium whitespace-nowrap flex-none"
              id="toggle-about-preview"
              phx-click={JS.toggle(to: "#aboutPreview")}
            >
              {gettext("Preview")}
            </button>
          </div>
          <%!-- the editor of an entry, with the pictures taken out: About
             stands in the band under every page and carries words, not
             a gallery. One hook, one behaviour, one set of keys. The bar
             follows the heading straight, so the two share a top. --%>
          <%!-- one item of the section's grid: the bar and the box are one
             frame --%>
          <div class="about-frame">
            <.md_bar id="aboutBar" files={false} compact />
            <%!-- the section names the one field, so its label is for a
             screen reader only --%>
            <label class="sr" for="setting-about_markdown">
              {gettext("About this blog")}
            </label>
            <div
              id="setting-about_markdown"
              class="ed-body ed-cm boxed-cm"
              phx-hook="BodyEd"
              phx-update="ignore"
              data-event="about_changed"
              data-bar="#aboutBar"
              data-files="false"
              data-label={gettext("About this blog, Markdown")}
              data-placeholder={
                gettext("Who writes here, and what this blog is. Markdown works: ## for a heading.")
              }
            >
              <textarea>{@settings.about_markdown}</textarea>
            </div>
          </div>
          <%!-- the rendered words, on demand: JS.toggle keeps them open
             across every redraw the saving sends. Help text sits below
             the field like every other setting on this screen. --%>
          <p class="hint !mt-[8px] mb-[8px]" id="aboutWhere">
            {gettext("A few lines about the blog, shown in the site footer.")}
          </p>
          <div class="md-preview mt-[8px] pt-3 border-t border-hair hidden" id="aboutPreview">
            {Phoenix.HTML.raw(@about_html)}
          </div>

          <.section id="set-front">{gettext("Front page")}</.section>
          <.form for={@settings_form} id="front-page-form" phx-change="save_setting">
            <label class="flex gap-[10px] items-start py-2 cursor-pointer">
              <input
                type="radio"
                name="settings[front_page]"
                value="latest"
                checked={resolved_front_page(@settings, @pages) == nil}
                class="w-auto flex-none mt-[3px]"
                style="accent-color:var(--tt-accent)"
              />
              <span>
                <span class="text-[14.5px] font-medium">{gettext("Latest entries")}</span>
                <br />
                <span class="optnote text-[12.5px] lg:text-[14px] text-faint lg:text-dim">
                  {gettext("Published entries, newest first.")}
                </span>
              </span>
            </label>
            <label class={[
              "flex gap-[10px] items-start py-2",
              @pages == [] && "opacity-60"
            ]}>
              <input
                type="radio"
                name="settings[front_page]"
                value={@pages != [] && "page:#{fixed_front_page(@settings, @pages).id}"}
                checked={resolved_front_page(@settings, @pages) != nil}
                disabled={@pages == []}
                class="w-auto flex-none mt-[3px]"
                style="accent-color:var(--tt-accent)"
              />
              <span>
                <span class="text-[14.5px] font-medium">{gettext("A fixed page")}</span>
                <br />
                <span class="optnote text-[12.5px] lg:text-[14px] text-faint lg:text-dim">
                  <%= if @pages == [] do %>
                    {gettext(
                      "One of your pages becomes the front door. The blog list keeps /blog either way. There are no pages yet: this choice unlocks with the first one you write."
                    )}
                  <% else %>
                    {gettext("A page you choose. The list of entries stays at")}
                    <code class="font-mono text-[12.5px]">/blog</code>.
                  <% end %>
                </span>
              </span>
            </label>
            <div
              :if={resolved_front_page(@settings, @pages) != nil}
              class="py-3 sm:max-w-[240px]"
              id="front-page-choice"
            >
              <%!-- its own name: with the radios' name, its value would
                 shadow a click back to "Latest entries" --%>
              <label class="lab block mb-[5px]" for="setting-front_page">{gettext("The page")}</label>
              <select id="setting-front_page" name="settings[front_page_choice]">
                <option
                  :for={page <- @pages}
                  value={"page:#{page.id}"}
                  selected={@settings.front_page == "page:#{page.id}"}
                >
                  {Articles.display_title(page)}
                </option>
              </select>
            </div>
            <div class="drow gtop">
              <label class="lab" for="setting-posts_per_page">{gettext("Entries per page")}</label>
              <span class="val">
                <select
                  id="setting-posts_per_page"
                  name="settings[posts_per_page]"
                  class="!w-[112px]"
                >
                  <option
                    :for={size <- page_sizes(@settings.posts_per_page)}
                    value={size}
                    selected={@settings.posts_per_page == size}
                  >
                    {size}
                  </option>
                </select>
                <p :if={@errors[:posts_per_page]} class="text-julia text-[13px] mt-[6px]">
                  {gettext("The value must be %{rule}.", rule: @errors[:posts_per_page])}
                </p>
              </span>
            </div>
          </.form>

          <.section id="set-access">{gettext("Access")}</.section>
          <%!-- Two choices and the field that belongs to the second one.
             No rules between them: they are one question, not three
             rows of a list, and a line under the last choice cut the
             password field away from the word it serves. The field is
             indented to the text column of the choices instead, so it
             reads as what "Password-protected" needs. The radios carry
             a size of their own, so that indent is one number and not
             a browser's idea of a radio. --%>
          <.form for={@settings_form} id="access-form" phx-change="save_setting">
            <label class="flex gap-[10px] items-start py-2 cursor-pointer">
              <input
                type="radio"
                name="settings[site_visibility]"
                value="public"
                checked={@settings.site_visibility == "public"}
                class="w-4 h-4 flex-none mt-[2px]"
                style="accent-color:var(--tt-accent)"
              />
              <span>
                <span class="text-[14.5px] font-medium">{gettext("Public")}</span>
                <br />
                <span class="optnote text-[12.5px] lg:text-[14px] text-faint lg:text-dim">
                  {gettext("Anyone can read the blog.")}
                </span>
              </span>
            </label>
            <label class="flex gap-[10px] items-start py-2 cursor-pointer">
              <input
                type="radio"
                name="settings[site_visibility]"
                value="protected"
                checked={@settings.site_visibility == "protected"}
                class="w-4 h-4 flex-none mt-[2px]"
                style="accent-color:var(--tt-accent)"
              />
              <span>
                <span class="text-[14.5px] font-medium">{gettext("Password-protected")}</span>
                <br />
                <span class="optnote text-[12.5px] lg:text-[14px] text-faint lg:text-dim">
                  {gettext("One password for the whole blog. Search engines see nothing.")}
                </span>
              </span>
            </label>
            <%!-- the field is short, the sentence under it is not: the
               hint keeps the width of the column --%>
            <div class="pl-[26px] pb-3" id="pwRow">
              <label class="lab block mb-[5px]" for="setting-site_password">
                {gettext("Blog password")}
              </label>
              <input
                type="text"
                id="setting-site_password"
                name="settings[site_password]"
                value={@settings_form[:site_password].value}
                placeholder={gettext("Choose a password")}
                phx-debounce="300"
                class="sm:max-w-[240px]"
              />
              <div class="hint">
                {gettext("Every entry mail carries it, so subscribers have it too.")}
              </div>
            </div>
          </.form>

          <.section id="set-comments">{gettext("Comments")}</.section>
          <.form for={@settings_form} id="comments-form" phx-change="save_setting">
            <label class="opt py-2">
              <input type="hidden" name="settings[comments_require_confirmation]" value="false" />
              <input
                type="checkbox"
                id="setting-comments_require_confirmation"
                name="settings[comments_require_confirmation]"
                value="true"
                checked={@settings.comments_require_confirmation}
              />
              <span>
                {gettext("Confirm comments by email")}
                <span class="note" id="setCmtNote">
                  {comments_note(@settings.comments_require_confirmation)}
                </span>
              </span>
            </label>
            <label class="opt py-2">
              <input type="hidden" name="settings[notify_on_comment]" value="false" />
              <input
                type="checkbox"
                id="setting-notify_on_comment"
                name="settings[notify_on_comment]"
                value="true"
                checked={@settings.notify_on_comment}
              />
              <span>
                {gettext("Email new comments")}
                <span class="note" id="setNotifyNote">
                  {notify_note(@settings.notify_on_comment)}
                </span>
              </span>
            </label>
          </.form>

          <.section id="set-users">{gettext("Users")}</.section>
          <div id="usersList">
            <div
              :for={user <- @users}
              class="py-3 border-b border-hair flex items-center gap-3"
              id={"user-#{user.id}"}
            >
              <div class="flex-1 min-w-0">
                <div class="flex items-center gap-[10px] flex-wrap">
                  <span class="rowp">{Accounts.display_name(user)}</span>
                  <span
                    :if={user.id == @current_scope.user.id}
                    class="text-[13px] text-dim font-normal -ml-1"
                  >
                    ({gettext("you")})
                  </span>
                  <span
                    :if={
                      user.id != @current_scope.user.id and
                        to_string(user.id) in @online_ids
                    }
                    class="text-julia text-[12.5px] font-semibold inline-flex items-center gap-[6px]"
                  >
                    <span class="dot live"></span>{gettext("here now")}
                  </span>
                </div>
                <p class="note !mt-[3px]">
                  {user_meta(user)}
                  <span :if={delete_block(user, @users, @current_scope.user)} class="text-faint">
                    · {delete_block(user, @users, @current_scope.user)}
                  </span>
                </p>
              </div>
              <span class="flex gap-1 -mr-[10px] flex-none">
                <button
                  :if={Accounts.pending?(user)}
                  class="btn quiet sm"
                  id={"invite-again-#{user.id}"}
                  phx-click="invite_again"
                  phx-value-id={user.id}
                >
                  {gettext("Send the link again")}
                </button>
                <button
                  :if={user.id != @current_scope.user.id}
                  class="btn quiet sm danger"
                  id={"delete-user-#{user.id}"}
                  phx-click="ask_delete"
                  phx-value-id={user.id}
                  disabled={delete_block(user, @users, @current_scope.user) != nil}
                >
                  {gettext("Delete")}
                </button>
              </span>
            </div>
          </div>

          <%!-- The next admin, by address. Nothing is handed over by
             hand: the link goes to the inbox, and whoever opens that
             inbox is who the account belongs to. --%>
          <.form for={@invite_form} id="invite-form" phx-submit="invite" class="mt-3">
            <div class="drow">
              <label class="lab" for="invite-email">{gettext("Invite an admin")}</label>
              <span class="val">
                <span class="flex flex-col sm:flex-row sm:items-center gap-2">
                  <span class="w-full sm:flex-1 min-w-0">
                    <input
                      type="email"
                      id="invite-email"
                      name="user[email]"
                      value={@invite_email}
                      autocomplete="off"
                      spellcheck="false"
                      autocapitalize="off"
                      placeholder={gettext("name@example.org")}
                    />
                  </span>
                  <button class="btn w-full sm:w-auto flex-none" type="submit" id="invite-send">
                    {gettext("Send the link")}
                  </button>
                </span>
                <div class="hint">
                  {gettext("The link sets the first password. It works once, for a week.")}
                </div>
                <%!-- What went wrong wears the colour that means "read
                   this"; what worked stays quiet. --%>
                <p
                  :if={@invite_note}
                  class={["mt-[7px]", if(@invite_sent, do: "note", else: "text-julia text-[13px]")]}
                  id="inviteState"
                >
                  {@invite_note}
                </p>
              </span>
            </div>
          </.form>

          <.section id="set-media">{gettext("Pictures & videos")}</.section>
          <.form for={@settings_form} id="images-form" phx-change="save_setting">
            <div class="drow">
              <label class="lab" for="setting-image_max_edge">
                {gettext("Largest picture size")}
              </label>
              <span class="val">
                <span class="addr">
                  <input
                    type="number"
                    id="setting-image_max_edge"
                    name="settings[image_max_edge]"
                    value={@settings_form[:image_max_edge].value}
                    min="800"
                    step="80"
                    class="sm:max-w-[240px]"
                    phx-debounce="400"
                  />
                  <span class="pre">px</span>
                </span>
                <p :if={@errors[:image_max_edge]} class="text-julia text-[13px] mt-[6px]">
                  {gettext("The value must be %{rule}.", rule: @errors[:image_max_edge])}
                </p>
                <div class="hint">
                  {gettext(
                    "The longest side, in pixels. Originals are kept; smaller pictures are never enlarged."
                  )}
                </div>
              </span>
            </div>
          </.form>

          <.form for={@settings_form} id="videos-form" phx-change="save_setting" class="mt-3">
            <div class="drow">
              <label class="lab" for="setting-video_max_edge">
                {gettext("Largest video size")}
              </label>
              <span class="val">
                <span class="addr">
                  <input
                    type="number"
                    id="setting-video_max_edge"
                    name="settings[video_max_edge]"
                    value={@settings_form[:video_max_edge].value}
                    min="480"
                    step="80"
                    class="sm:max-w-[240px]"
                    phx-debounce="400"
                  />
                  <span class="pre">px</span>
                </span>
                <p :if={@errors[:video_max_edge]} class="text-julia text-[13px] mt-[6px]">
                  {gettext("The value must be %{rule}.", rule: @errors[:video_max_edge])}
                </p>
                <div class="hint">
                  {gettext(
                    "The longest side, in pixels. Each video is converted once, in the background; a new value applies to the next one."
                  )}
                </div>
              </span>
            </div>
          </.form>

          <%!-- Operator and maintenance settings stay tucked into one calm
               disclosure so routine blog settings stay concise, while every
               sidebar link or section jump opens them cleanly on demand. --%>
          <details id="installationPanel" class="install-fold" phx-hook=".KeepOpen">
            <script :type={Phoenix.LiveView.ColocatedHook} name=".KeepOpen">
              export default {
                beforeUpdate() { this.wasOpen = this.el.open },
                updated() { if (this.wasOpen) this.el.open = true }
              }
            </script>
            <summary class="install-summary" id="set-install">
              <span class="min-w-0 block">
                <span class="install-title inline-flex items-center gap-2">
                  <span class="set-h !m-0">
                    {gettext("Installation")}
                  </span>
                  <svg
                    class="install-chev flex-none"
                    width="15"
                    height="15"
                    viewBox="0 0 16 16"
                    fill="none"
                    stroke="currentColor"
                    stroke-width="1.8"
                    stroke-linecap="round"
                    stroke-linejoin="round"
                    aria-hidden="true"
                  >
                    <path d="M3.5 6 8 10.5 12.5 6" />
                  </svg>
                </span>
                <span class="note block mt-1 !text-[13.5px]">
                  {gettext("Storage, theme, backup, import and version.")}
                </span>
              </span>
            </summary>
            <div class="install-body">
              <.section id="set-storage" class="set-group-start">{gettext("Storage")}</.section>
              <.form for={@settings_form} id="upload-form" phx-change="save_setting">
                <div class="drow">
                  <label class="lab" for="setting-max_upload_mb">{gettext("Upload size limit")}</label>
                  <span class="val">
                    <span class="addr">
                      <input
                        type="number"
                        id="setting-max_upload_mb"
                        name="settings[max_upload_mb]"
                        value={@settings.max_upload_mb}
                        min="10"
                        max="2048"
                        step="1"
                        phx-debounce="500"
                        class="sm:max-w-[240px]"
                      />
                      <span class="pre">{gettext("MB")}</span>
                    </span>
                    <p :if={@errors[:max_upload_mb]} class="text-julia text-[13px] mt-[6px]">
                      {gettext("The value must be %{rule}.", rule: @errors[:max_upload_mb])}
                    </p>
                  </span>
                  <div class="hint">
                    {gettext(
                      "The largest picture, video or import zip the site takes. A few minutes of phone video weigh a few hundred MB."
                    )}
                  </div>
                </div>
              </.form>

              <%!-- What is on the volume, folder by folder, and what is left
             of it. The counts are walked on every render of this
             screen, which one person opens now and then. --%>
              <div class="drow">
                <span class="lab">{gettext("Space in use")}</span>
                <span class="val">
                  <table class="tally" id="storageTally">
                    <thead>
                      <tr>
                        <th>{gettext("Folder")}</th>
                        <th class="n">{gettext("Files")}</th>
                        <th class="n">{gettext("Size")}</th>
                      </tr>
                    </thead>
                    <tbody>
                      <tr :for={row <- @usage} id={"usage-#{row.dir}"}>
                        <td>
                          <span class="p">{row.dir}/</span>
                          <span class="note">{dir_note(row.dir)}</span>
                        </td>
                        <td class="n num">{row.files}</td>
                        <td class="n num">{human_size(row.bytes)}</td>
                      </tr>
                      <tr id="usage-db">
                        <td>
                          <span class="p-plain">{gettext("Database")}</span>
                          <span class="note">{gettext("one SQLite file")}</span>
                        </td>
                        <td class="n num">1</td>
                        <td class="n num">{@db_size}</td>
                      </tr>
                    </tbody>
                    <tfoot>
                      <tr id="usage-total">
                        <td>{gettext("Total")}</td>
                        <td class="n num">{@usage_files}</td>
                        <td class="n num">{@usage_size}</td>
                      </tr>
                      <tr :if={@free_size} id="usage-free">
                        <td>{gettext("Free on this volume")}</td>
                        <td></td>
                        <td class="n num">{@free_size}</td>
                      </tr>
                    </tfoot>
                  </table>
                </span>
                <%!-- where the installation lies, folded away so raw paths do
               not crowd routine settings visits --%>
                <details class="paths-fold mt-3" id="storageDetails">
                  <summary class="text-[13px] text-dim cursor-pointer select-none hover:text-ink">
                    <svg
                      class="fold-chev"
                      width="12"
                      height="12"
                      viewBox="0 0 12 12"
                      fill="none"
                      stroke="currentColor"
                      stroke-width="1.6"
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      aria-hidden="true"
                    >
                      <path d="M4.5 2.5 8 6l-3.5 3.5" />
                    </svg>
                    {gettext("Installation paths")}
                  </summary>
                  <dl class="paths" id="storagePaths">
                    <dt>{gettext("Uploads")}</dt>
                    <dd><code>{@uploads_root}</code></dd>
                    <dt>{gettext("Database")}</dt>
                    <dd><code>{@db_path}</code></dd>
                  </dl>
                  <p class="hint">{gettext("A copy of the volume is a copy of the site.")}</p>
                </details>
              </div>
              <div class="mt-3">
                <button class="btn" phx-click="clear_cache">{gettext("Clear image cache")}</button>
                <p class="hint">
                  {gettext("Display sizes are made again when a page asks for them.")}
                </p>
              </div>

              <.section id="set-theme">{gettext("Theme")}</.section>
              <p class="note mb-[10px]">
                {gettext(
                  "The colours of the blog and this admin area, in one CSS file. Your changes are kept when Texttile updates."
                )}
              </p>
              <%!-- the theme is code, and most visits never touch it: the
             field opens on demand, and JS.toggle keeps it open across
             every redraw the saving sends --%>
              <p>
                <button
                  type="button"
                  class="btn"
                  id="open-theme"
                  phx-click={JS.toggle(to: "#themeBox")}
                >
                  {gettext("Edit theme.css")}
                </button>
              </p>
              <div id="themeBox" class="hidden mt-3">
                <.form
                  for={@settings_form}
                  id="theme-form"
                  phx-change="save_setting"
                  phx-hook=".ThemeRefresh"
                >
                  <span class="labrow">
                    <label class="lab" for="setting-theme_css">theme.css</label>
                    <%!-- emptying a twelve-row field by hand to get the default
                 back is no way to ask for it --%>
                    <button
                      :if={@settings.theme_css != ""}
                      type="button"
                      class="link"
                      id="reset-theme"
                      phx-click="ask_reset_theme"
                    >
                      {gettext("Reset")}
                    </button>
                  </span>
                  <textarea
                    wrap="off"
                    id="setting-theme_css"
                    name="settings[theme_css]"
                    rows="12"
                    spellcheck="false"
                    class="font-mono text-[12.5px] leading-[1.65]"
                    phx-debounce="300"
                  >{@settings_form[:theme_css].value}</textarea>
                  <%!-- a theme sets the tokens above and nothing else; what
                 else it declares is not stored, and this says so --%>
                  <p :if={@theme_ignored != []} id="theme-ignored" class="note mt-2">
                    {gettext("Not a theme token, so left out: %{names}",
                      names: Enum.join(@theme_ignored, ", ")
                    )}
                  </p>
                </.form>
              </div>
              <script :type={Phoenix.LiveView.ColocatedHook} name=".ThemeRefresh">
                export default {
                  mounted() {
                    this.handleEvent("theme_saved", () => {
                      const link = document.querySelector('link[href^="/theme.css"]')
                      if (link) link.href = "/theme.css?v=" + Date.now()
                    })
                  }
                }
              </script>

              <.section id="set-backup">{gettext("Backup")}</.section>
              <div id="backupSection">
                <.form for={@settings_form} id="backup-form" phx-change="save_setting">
                  <label class="opt">
                    <input type="hidden" name="settings[backup_enabled]" value="false" />
                    <input
                      type="checkbox"
                      id="setting-backup_enabled"
                      name="settings[backup_enabled]"
                      value="true"
                      checked={@settings.backup_enabled}
                    />
                    <span>
                      {gettext("Enable backup downloads")}
                      <span class="note block" id="setBackupNote">
                        <%= if @settings.backup_enabled do %>
                          {gettext("On: a client with the token may fetch.")}
                        <% else %>
                          {gettext("Off:")}
                          <code class="font-mono text-[12.5px]">/backup</code> {gettext("is closed.")}
                        <% end %>
                      </span>
                    </span>
                  </label>
                </.form>
                <%!-- how the switch is used, under the switch --%>
                <p class="note mt-2 mb-2 leading-[1.6]" id="backupHow">
                  {gettext("Run")}
                  <code class="font-mono text-[12.5px]">scripts/texttile-backup.sh</code>
                  {gettext(
                    "from the repository on a machine you keep, and it downloads the database and every upload from here."
                  )}
                </p>

                <%!-- The word is shown once and has to reach a configuration
               file somewhere else, so it is handed over the way the
               editor hands over the lines of an entry: touching it
               picks all of it, and Copy says what it did. --%>
                <div class="drow backup-more" id="backupTokenRow" phx-hook="CopyOut">
                  <span class="labrow">
                    <span class="lab">{gettext("Token")}</span>
                    <button
                      :if={@backup_token}
                      type="button"
                      class="link"
                      id="copyBackupToken"
                      data-copy
                    >
                      {gettext("Copy")}
                    </button>
                  </span>
                  <span class="val">
                    <%= if @backup_token do %>
                      <textarea
                        id="backupToken"
                        class="sharelines block break-all bg-wash px-[10px] py-2 text-[12.5px] leading-[1.5]"
                        style="border-radius: var(--tt-radius); border: 1px solid var(--tt-rule)"
                        readonly
                        spellcheck="false"
                        aria-label={gettext("The backup token")}
                      >{@backup_token}</textarea>
                      <p class="note mt-[6px]">
                        {gettext(
                          "Write it into the configuration of your backup machine now. It is never shown again."
                        )}
                      </p>
                    <% else %>
                      <span class="note" id="backupTokenState">
                        {token_state(@settings.backup_token_hash)}
                      </span>
                    <% end %>
                    <p class="mt-2">
                      <button
                        :if={@settings.backup_token_hash == ""}
                        type="button"
                        class="btn"
                        id="makeBackupToken"
                        phx-click="make_backup_token"
                      >
                        {gettext("Create a token")}
                      </button>
                      <button
                        :if={@settings.backup_token_hash != ""}
                        type="button"
                        class="btn"
                        id="replaceBackupToken"
                        phx-click="ask_replace_token"
                      >
                        {gettext("Replace the token")}
                      </button>
                    </p>
                  </span>
                  <div class="hint">
                    {gettext(
                      "Read-only. Keep it like a password: the database holds every account and every reader's address."
                    )}
                  </div>
                </div>

                <.form
                  for={@settings_form}
                  id="backup-ips-form"
                  class="backup-more"
                  phx-change="save_setting"
                >
                  <div class="drow">
                    <label class="lab" for="setting-backup_allowed_ips">
                      {gettext("Allowed IP addresses")}
                    </label>
                    <span class="val">
                      <input
                        type="text"
                        id="setting-backup_allowed_ips"
                        name="settings[backup_allowed_ips]"
                        value={@settings.backup_allowed_ips}
                        placeholder={gettext("Any address")}
                        phx-debounce="500"
                        class="sm:max-w-[240px]"
                      />
                      <p :if={@errors[:backup_allowed_ips]} class="text-julia text-[13px] mt-[6px]">
                        {@errors[:backup_allowed_ips]}
                      </p>
                    </span>
                    <div class="hint">
                      {gettext(
                        "Separated by commas. Empty, the token alone decides. Behind a proxy it is a second lock, never the first."
                      )}
                    </div>
                  </div>
                </.form>

                <div class="drow backup-more">
                  <span class="lab">{gettext("Last fetched")}</span>
                  <span class="val" id="backupLastAccess">{last_access_line(@backup_access)}</span>
                </div>
              </div>

              <.section id="set-import">{gettext("Import")}</.section>
              <p class="note mb-2 leading-[1.6]">
                {gettext(
                  "Bring entries over from another blog: a zip of Markdown, settings and pictures."
                )}
                {gettext("See")} <.import_doc />.
              </p>
              <p>
                <.link navigate={~p"/admin/settings/import"} class="btn" id="open-import">
                  {gettext("Open the import")}
                </.link>
              </p>

              <%!-- Which build runs. The number stays behind the sign-in:
             a public version tells an attacker which holes to try. --%>
              <.section id="set-version">{gettext("Version")}</.section>
              <div class="drow">
                <span class="lab">{gettext("This installation")}</span>
                <span class="val num" id="appVersion">{Texttile.version()}</span>
                <div class="hint">
                  {gettext("Include this number when you report a problem.")}
                </div>
              </div>
            </div>
          </details>
        </div>
      </div>

      <.ask
        :if={@confirm_delete}
        heading={
          gettext("Delete the account of %{name}?", name: Accounts.display_name(@confirm_delete))
        }
        ok={gettext("Delete the account")}
        on_ok="delete_user"
        on_cancel="cancel_delete"
      >
        <p>
          <b>{Accounts.display_name(@confirm_delete)}</b>
          {gettext(
            "can no longer sign in from the moment you confirm, and every session open right now ends. What %{name} already wrote stays, and keeps this name: the entries, the images, the comments and every line of every Log belong to the site, not to the account. Readers see no difference; here the name says the account is gone.",
            name: Accounts.display_name(@confirm_delete)
          )}
          <br />
          <br />
          {gettext(
            "There is no undo, and the address is free again: you can invite it back as a new account. While it stands in ADMIN_USERS, the next start of the server invites it by itself, so take it out of there as well."
          )}
        </p>
      </.ask>

      <.ask
        :if={@confirm_token}
        heading={gettext("Replace the backup token?")}
        ok={gettext("Replace it")}
        on_ok="replace_backup_token"
        on_cancel="cancel_delete"
      >
        <p>
          {gettext(
            "The token in service stops opening anything the moment you confirm, and your backup machine gets nothing until you write the new one into its configuration."
          )}
          <br />
          <br />
          {gettext(
            "Do this when a token may have got out, and after that whenever you like: the copies you already keep are untouched by it."
          )}
        </p>
      </.ask>

      <.ask
        :if={@confirm_theme}
        heading={gettext("Reset the theme?")}
        ok={gettext("Reset the theme")}
        on_ok="reset_theme"
        on_cancel="cancel_delete"
      >
        <p>
          {gettext(
            "The site wears the iris default again the moment you confirm. Your theme.css is gone, and there is no undo, so copy it first if you may want it back."
          )}
        </p>
      </.ask>
    </Layouts.app>
    """
  end

  attr :id, :string, required: true
  attr :class, :string, default: nil
  slot :inner_block, required: true

  defp section(assigns) do
    ~H"""
    <h2 class={["set-h", @class]} id={@id}>{render_slot(@inner_block)}</h2>
    """
  end

  # The sections of the screen in their exact order, matching both
  # the sidebar rail and the page body one-to-one.
  defp sections do
    [
      {"set-site", gettext("Site")},
      {"set-about", gettext("About this blog")},
      {"set-front", gettext("Front page")},
      {"set-access", gettext("Access")},
      {"set-comments", gettext("Comments")},
      {"set-users", gettext("Users")},
      {"set-media", gettext("Pictures & videos")},
      {"set-install", gettext("Installation")}
    ]
  end
end
