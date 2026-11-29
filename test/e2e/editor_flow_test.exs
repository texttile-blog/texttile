defmodule TexttileWeb.E2E.EditorFlowTest do
  use TexttileWeb.E2E

  alias Texttile.Articles

  describe "writing" do
    test "a new text: title and body autosave, the live preview renders", %{conn: conn} do
      conn
      |> sign_in()
      |> click_button("New entry")
      |> assert_has("#edTitle")
      |> fill_in("Title", with: "Fourteen doors")
      |> type(".ed-cm .cm-content", "## The doors\n\nSome are **wooden**, some are not.")
      # the live preview: the heading line is styled, the caret's line
      # stays raw, and the finished bold line hides its asterisks
      |> assert_has(".cm-mdh2", text: "The doors")

      article =
        eventually(fn ->
          case Articles.list_articles() do
            [%{body: body} = article] when body != "" -> article
            _ -> nil
          end
        end)

      assert article.title == "Fourteen doors"
      assert article.body =~ "## The doors"
      assert article.body =~ "**wooden**"

      # everything is still there after a full reload
      conn
      |> open_editor(article.id)
      |> evaluate(
        "() => document.getElementById('edTitle').value",
        [is_function: true],
        &assert(&1 == "Fourteen doors")
      )
      |> assert_has(".ed-cm", text: "The doors")
    end

    test "the formatting bar writes markdown through the same commands", %{conn: conn} do
      conn =
        conn
        |> sign_in()
        |> click_button("New entry")
        |> type(".ed-cm .cm-content", "strong words")

      # select the line, then bold it from the bar
      conn
      |> press(".ed-cm .cm-content", "ControlOrMeta+a")
      |> click("[data-cmd=bold]")

      eventually(fn ->
        match?([%{body: "**strong words**"}], Articles.list_articles())
      end)
    end
  end

  describe "publish" do
    test "an empty live address can be restored after reloading the editor", %{conn: conn, kb: kb} do
      article = draft!(kb, "Doors")
      {:ok, article} = Articles.publish(article, kb)

      conn =
        conn
        |> sign_in()
        |> open_editor(article.id)
        |> click("#edSlug")
        |> press("#edSlug", "ControlOrMeta+a")
        |> press("#edSlug", "Backspace")
        |> click("#slugSet")
        |> assert_has("#dialog", text: "no address of its own")
        |> click("#dialog-ok")

      eventually(fn -> Articles.get_article!(article.id).slug == nil end)

      conn
      |> open_editor(article.id)
      |> type("#edSlug", "restored-doors")
      |> click("#slugSet")
      |> click("#dialog-ok")
      |> assert_has(~s(#openEntryLink[href$="/restored-doors"]))

      assert Articles.get_article!(article.id).slug == "restored-doors"
    end

    test "one click publishes; the chevron menu unpublishes", %{conn: conn} do
      conn =
        conn
        |> sign_in()
        |> click_button("New entry")
        |> fill_in("Title", with: "Going live")
        |> click_button("#stateBtn .main", "Publish")
        |> assert_has("#stateWord", text: "Live")
        |> assert_has("#openEntryLink")

      assert [%{status: "published", slug: "going-live"}] = Articles.list_articles()

      conn
      |> click("#stateChev")
      |> click_button("Unpublish")
      |> assert_has("#stateWord", text: "Draft")

      assert [%{status: "draft"}] = Articles.list_articles()
    end

    test "a live entry opens at its dated address through the bar", %{conn: conn} do
      today = Date.utc_today()

      conn =
        conn
        |> sign_in()
        |> click_button("New entry")
        # a draft with no slug has no address of its own yet, and the
        # door is still there: it opens the same page by id, from the
        # one menu the bar carries
        |> click("#stateChev")
        |> assert_has("a#viewRow[href^='/preview/']", text: "Open the entry")
        |> click("#stateChev")
        |> fill_in("Title", with: "Going live")
        |> click_button("#stateBtn .main", "Publish")
        |> assert_has("#stateWord", text: "Live", exact: true)

      address =
        "/#{today.year}/#{String.pad_leading("#{today.month}", 2, "0")}/" <>
          "#{String.pad_leading("#{today.day}", 2, "0")}/going-live"

      conn
      |> assert_has("#stateBtn a#stateMain[href='#{address}']", text: "View")
      |> visit(address)
      |> assert_has("h1", text: "Going live")

      # the bare slug is not an address of the text
      conn |> visit("/going-live") |> assert_has("h1", text: "Nothing here")
    end
  end

  describe "the bar over the editor" do
    # The bar blurs what runs under it, and a blur makes an element its
    # own layer: the menu inside the bar can only rise as high as the
    # bar itself. While the bar stood level with the formatting bar,
    # the glyphs were painted over the open menu.
    @stacking """
    () => {
      const menu = document.querySelector("#navMenu")
      const bar = document.querySelector(".mdbar")
      const m = menu.getBoundingClientRect(), b = bar.getBoundingClientRect()
      const overlaps = m.right > b.left && m.left < b.right &&
                       m.bottom > b.top && m.top < b.bottom
      if (!overlaps) return "the two never meet"
      const top = document.elementFromPoint(Math.min(m.right, b.right) - 6,
                                            Math.max(m.top, b.top) + 12)
      return menu.contains(top) ? "menu" : "covered"
    }
    """

    test "the open menu stands over the formatting glyphs", %{conn: conn} do
      conn
      |> sign_in()
      |> click_button("New entry")
      |> assert_has(".mdbar")
      |> click("#wmBtn")
      |> assert_has("#navMenu", text: "View site")
      |> evaluate(@stacking, [is_function: true], &assert(&1 == "menu"))
    end

    # The chevron used to be a toggle, and a click on an open menu is
    # also a click away from it. The menu answered both, closed on the
    # one and opened again on the other, so it never went down.
    test "a second click on the chevron closes the menu again", %{conn: conn} do
      conn
      |> sign_in()
      |> click_button("New entry")
      |> click("#stateChev")
      |> assert_has("#stateMenu", text: "Save version")
      |> click("#stateChev")
      |> refute_has("#stateMenu")
      |> click("#stateChev")
      |> assert_has("#stateMenu", text: "Save version")
    end

    test "the site opens beside the admin area, in its own tab", %{conn: conn} do
      conn
      |> sign_in()
      |> click("#wmBtn")
      |> assert_has(~s(#navMenu a[href="/"][target="_blank"][rel="noopener"]),
        text: "View site"
      )
    end
  end

  describe "tags" do
    test "the suggestions add a tag to the entry", %{conn: conn} do
      other = Articles.create_draft(user_fixture(%{display_name: "julia"}))
      {:ok, other} = other
      {:ok, _} = Articles.update_settings(other, %{tags: "sea, fog"})

      conn
      |> sign_in()
      |> click_button("New entry")
      |> fill_in("Title", with: "Tagged by hand")
      |> click("#tagchip-sea")
      |> assert_has("#edTags[value='sea']")
      |> refute_has("#tagchip-sea")
      |> click("#tagchip-fog")
      |> assert_has("#edTags[value='sea, fog']")
      |> refute_has("#tagchip-fog")
    end

    test "a half-written word is no tag until a comma or the way out",
         %{conn: conn} do
      session =
        conn
        |> sign_in()
        |> click_button("New entry")
        |> fill_in("Title", with: "Half a tag")
        |> type("#edTags", "har")

      # "har" is three letters on the way to "harbor" and nothing else.
      Process.sleep(600)

      session
      |> refute_has("#tagchip-har")
      |> refute_has("#tagPick")

      assert Enum.all?(Articles.list_articles(), &(&1.tags == ""))

      # the comma ends the word, and only then is it a tag
      session = type(session, "#edTags", "bor,")

      eventually(fn -> Enum.any?(Articles.list_articles(), &(&1.tags == "harbor")) end)

      # what stands in the field after the comma follows on the way out
      session = type(session, "#edTags", " pier")
      Process.sleep(600)
      assert Enum.any?(Articles.list_articles(), &(&1.tags == "harbor"))

      click(session, "#edTitle")
      eventually(fn -> Enum.any?(Articles.list_articles(), &(&1.tags == "harbor, pier")) end)
    end

    test "Enter finishes the word the same way a comma does", %{conn: conn} do
      conn
      |> sign_in()
      |> click_button("New entry")
      |> fill_in("Title", with: "Tagged with Enter")
      |> type("#edTags", "harbor")
      |> press("#edTags", "Enter")
      |> evaluate(
        "() => document.getElementById('edTags').value",
        [is_function: true],
        fn value ->
          assert value == "harbor, "
        end
      )

      eventually(fn -> Enum.any?(Articles.list_articles(), &(&1.tags == "harbor")) end)
    end

    test "a word the blog does not know stands in the menu as the only row",
         %{conn: conn} do
      {:ok, other} = Articles.create_draft(user_fixture(%{display_name: "julia"}))
      {:ok, _} = Articles.update_settings(other, %{tags: "harbor"})

      session =
        conn
        |> sign_in()
        |> click_button("New entry")
        |> fill_in("Title", with: "A tag of its own")
        |> type("#edTags", "estuary")
        |> assert_has(~s(#tagMenu li.fresh[data-tag="estuary"]))
        |> assert_has("#tagMenu li", count: 1)

      # and the marked row is the one Enter takes
      press(session, "#edTags", "Enter")
      eventually(fn -> Enum.any?(Articles.list_articles(), &(&1.tags == "estuary")) end)
    end

    test "a tag nobody else carries leaves the blog when it leaves the field",
         %{conn: conn} do
      conn
      |> sign_in()
      |> click_button("New entry")
      |> fill_in("Title", with: "Only tag")
      |> type("#edTags", "lonely,")

      eventually(fn -> "lonely" in Articles.known_tags() end)

      conn
      |> press("#edTags", "ControlOrMeta+a")
      |> press("#edTags", "Backspace")
      |> click("#edTitle")

      eventually(fn -> "lonely" not in Articles.known_tags() end)
    end
  end

  describe "versions" do
    test "save, edit, save: the diff shows what changed, restore puts it back",
         %{conn: conn} do
      conn =
        conn
        |> sign_in()
        |> click_button("New entry")
        |> fill_in("Title", with: "Versioned")
        |> type(".ed-cm .cm-content", "First words.")
        # the toast is the save itself answering
        |> assert_has("#toast", text: "Saved")
        |> click("#stateChev")
        |> click_button("#saveVersionRow", "Save version")
        |> assert_has("#stateLine", text: "Version saved")

      conn =
        conn
        |> press(".ed-cm .cm-content", "ControlOrMeta+a")
        |> type(".ed-cm .cm-content", "Second words.")
        |> click("#stateChev")
        |> click_button("#saveVersionRow", "Save version")
        |> click_button(".tab", "Versions")
        |> assert_has("#versionsList .dif-add", text: "Second")
        |> assert_has("#versionsList .dif-del", text: "First")

      # the older version's restore puts the first text back; the
      # pre-restore state is snapshotted first, so nothing is lost
      conn
      |> click("#versionsList > div:nth-of-type(2) button", "Restore this version")
      |> assert_has("#toast", text: "restored")

      assert [article] = Articles.list_articles()
      assert article.body == "First words."
      assert Enum.any?(Articles.versions(article), &(&1.body == "Second words."))
    end
  end

  describe "the author" do
    # A closed select shows its options to nobody, Playwright included,
    # so the name the field stands on is read from the field itself.
    @author_field """
    () => document.querySelector("#edAuthor").selectedOptions[0].textContent.trim()
    """

    test "the field hands the entry to another admin, and the page says so",
         %{conn: conn, kb: kb} do
      anna = user_fixture(%{display_name: "Anna Berger"})
      article = published_post(user: kb, title: "Harbor mornings")

      conn =
        conn
        |> sign_in()
        |> open_editor(article.id)
        |> evaluate(@author_field, [is_function: true], &assert(&1 == "kb"))
        |> select("Author", option: "Anna Berger")
        |> assert_has("#state", text: "Saved")

      moved =
        eventually(fn ->
          match?(%{user_id: id} when id == anna.id, Articles.get_article!(article.id))
        end)

      assert moved

      # the move is the entry's own story, and the reader gets the name
      conn
      |> click_button(".tab", "Log")
      |> assert_has("#logList", text: "named Anna Berger as the author")
      |> open_page(Articles.public_path(article))
      |> assert_has("#by", text: "Anna Berger")
    end
  end

  describe "the log" do
    test "the Log tab tells the story of the text", %{conn: conn} do
      conn
      |> sign_in()
      |> click_button("New entry")
      |> fill_in("Title", with: "Logged")
      |> click_button("#stateBtn .main", "Publish")
      |> click_button(".tab", "Log")
      |> assert_has("#logList", text: "published the entry")
      |> assert_has("#logList", text: "started the entry")
    end
  end

  describe "the writing surface" do
    # The glyphs format the words under them, so they belong to the
    # words: the bar stands closer to the body than to the title.
    @bar_gaps """
    () => {
      const bar = document.querySelector(".mdbar").getBoundingClientRect()
      const title = document.querySelector("#edTitle").getBoundingClientRect()
      const body = document.querySelector("#edBodyHost").getBoundingClientRect()
      return [bar.top - title.bottom, body.top - bar.bottom]
    }
    """

    test "the formatting bar belongs to the body, not to the title", %{conn: conn} do
      conn
      |> sign_in()
      |> click_button("New entry")
      |> assert_has(".mdbar")
      |> evaluate(@bar_gaps, [is_function: true], fn [over, under] ->
        assert under < over
      end)
    end

    # The body says when it has the caret, and it says it on the edge
    # the title and the words stand on: the bar's rule and the caret
    # turn violet, and the line with the caret stands on a wash that
    # starts where the words start. Nothing of it is drawn at rest.
    @focus_signal """
    () => {
      const probe = document.createElement("i")
      probe.style.color = "var(--tt-accent)"
      document.body.append(probe)
      const accent = getComputedStyle(probe).color
      probe.remove()
      const content = document.querySelector(".ed-cm .cm-content")
      const washed = [...content.querySelectorAll(".cm-line")].filter(
        l => getComputedStyle(l).backgroundColor !== "rgba(0, 0, 0, 0)"
      )
      return {
        accent,
        washed: washed.length,
        wash_left: washed[0] ? washed[0].getBoundingClientRect().left : null,
        title_left: document.querySelector("#edTitle").getBoundingClientRect().left,
        bar: getComputedStyle(document.querySelector("#mdBar")).borderBottomColor,
        caret: getComputedStyle(content).caretColor,
        top: content.getBoundingClientRect().top
      }
    }
    """

    defp focus_signal(conn) do
      me = self()
      evaluate(conn, @focus_signal, [is_function: true], &send(me, {:focus_signal, &1}))
      assert_received {:focus_signal, signal}
      signal
    end

    test "the body shows that it has the caret, and stops when it loses it", %{conn: conn, kb: kb} do
      article = draft!(kb, "Doors", "The first paragraph.\n\nThe second paragraph.")
      conn = conn |> sign_in() |> open_editor(article.id)

      rest = focus_signal(conn)
      assert rest["washed"] == 0
      refute rest["bar"] == rest["accent"]

      conn = click(conn, ".ed-cm .cm-content .cm-line:first-child")

      focused =
        eventually(fn ->
          now = focus_signal(conn)
          # the rule's colour arrives over a short transition
          now["washed"] == 1 && now["bar"] == now["accent"] && now
        end)

      assert focused["caret"] == focused["accent"]
      # on the edge of the title, and nothing under the bar has moved
      assert_in_delta focused["wash_left"], focused["title_left"], 0.5
      assert focused["top"] == rest["top"]

      conn = press(conn, ".ed-cm .cm-content", "Escape")

      eventually(fn ->
        now = focus_signal(conn)
        now["washed"] == 0 && now["bar"] == rest["bar"]
      end)
    end

    # Violet means "you write here". The watcher's body is read-only,
    # so a click into it draws none of it.
    test "the watcher's body shows no caret signal", %{conn: conn, kb: kb} do
      article = draft!(kb, "Doors", "The first paragraph.")
      julia = user_fixture(%{display_name: "julia"})
      Texttile.Articles.Lock.acquire(article.id, julia.id, self())

      conn =
        conn
        |> sign_in()
        |> open_editor(article.id)
        |> assert_has("#bodyWrap.is-readonly")
        |> click(".ed-cm .cm-content .cm-line:first-child")

      now = focus_signal(conn)
      assert now["washed"] == 0
      refute now["bar"] == now["accent"]
    end

    # Until the editor's chunk arrives, the server's textarea is the
    # surface. It drew a hairline of its own beside the host's and
    # stood its words elsewhere, so every load flashed two lines and a
    # jump. This puts the server's markup back in place of the editor
    # and measures both: no more lines are drawn than the editor draws
    # (none around the body, the field's own box around About), and
    # the words stand where the editor's words stood.
    @seed_surface """
    async (host) => {
      const live = document.querySelector(host)
      const content = live.querySelector(".cm-content")
      const cs = getComputedStyle(content)
      const r = content.getBoundingClientRect()
      const editor = [r.left + parseFloat(cs.paddingLeft), r.top + parseFloat(cs.paddingTop)]

      const html = await (await fetch(location.href)).text()
      const seed = new DOMParser().parseFromString(html, "text/html").querySelector(host)
      live.replaceWith(document.importNode(seed, true))

      const el = document.querySelector(host)
      const drawn = [el, ...el.querySelectorAll("*")].filter(n => {
        const s = getComputedStyle(n)
        return s.boxShadow !== "none" || parseFloat(s.borderLeftWidth) > 0
      })
      const ta = el.querySelector("textarea")
      const ts = getComputedStyle(ta)
      const t = ta.getBoundingClientRect()
      const words = [
        t.left + parseFloat(ts.borderLeftWidth) + parseFloat(ts.paddingLeft),
        t.top + parseFloat(ts.borderTopWidth) + parseFloat(ts.paddingTop)
      ]
      return {lines: drawn.length, shift: words.map((v, i) => Math.abs(v - editor[i]))}
    }
    """

    for {surface, path, host, lines} <- [
          {"the body", :editor, "#edBodyHost", 0},
          {"About", "/admin/settings", "#setting-about_markdown", 0}
        ] do
      test "#{surface} draws no second line and no jump while the editor loads", %{
        conn: conn,
        kb: kb
      } do
        conn = sign_in(conn)

        conn =
          case unquote(path) do
            :editor -> open_editor(conn, draft!(kb).id)
            path -> open(conn, path)
          end

        conn
        |> assert_has("#{unquote(host)} .cm-content")
        |> evaluate(@seed_surface, [arg: unquote(host), is_function: true], fn result ->
          assert result["lines"] == unquote(lines)
          assert Enum.all?(result["shift"], &(&1 < 1))
        end)
      end
    end

    # The surface takes Tab as a character, so without a key that lets
    # go the body is a room with only a mouse for a door.
    test "Escape leaves the body", %{conn: conn} do
      conn
      |> sign_in()
      |> click_button("New entry")
      |> type(".ed-cm .cm-content", "Words.")
      |> assert_has(".cm-editor.cm-focused")
      |> press(".ed-cm .cm-content", "Escape")
      |> refute_has(".cm-editor.cm-focused")
    end

    # The body had no roof of its own: an oversize paste put a token in
    # the words, uploaded for as long as it took, and ended at the
    # parser. Now it is turned away before anything is written.
    test "a file over the roof never reaches the words", %{conn: conn} do
      {:ok, _} = Texttile.Settings.put(:max_upload_mb, 10)

      huge = Path.join(System.tmp_dir!(), "huge-#{System.unique_integer([:positive])}.jpg")
      {:ok, file} = File.open(huge, [:write])
      :ok = :file.pwrite(file, 11 * 1024 * 1024, <<0>>)
      :ok = File.close(file)

      conn
      |> sign_in()
      |> click_button("New entry")
      # The picker is in the markup before the editor's chunk has
      # loaded, and a file picked before that is lost in silence. The
      # surface and the picker's listener come up in the same step.
      |> assert_has(".ed-cm .cm-content")
      |> upload("Put pictures and videos in the text", huge)
      |> assert_has("#toast", text: "over the 10 MB roof")
      |> refute_has(".cm-content", text: "Uploading")
    end

    # The line drops, both pictures fail, the line comes back: one
    # button sends both again instead of a Retry per picture.
    test "failed pictures in the text go again with one button", %{conn: conn} do
      # two different pictures: the entry refuses the same one twice
      picture = fn width ->
        path = Path.join(System.tmp_dir!(), "e2e-#{System.unique_integer([:positive])}.png")
        {:ok, black} = Vix.Vips.Operation.black(width, 20)
        :ok = Vix.Vips.Image.write_to_file(black, path)
        path
      end

      conn
      |> sign_in()
      |> click_button("New entry")
      # the picker listens once the surface stands, see the roof test
      |> assert_has(".ed-cm .cm-content")
      |> evaluate(
        """
        () => {
          window.realSend = XMLHttpRequest.prototype.send
          XMLHttpRequest.prototype.send = function () {
            setTimeout(() => this.dispatchEvent(new Event("error")))
          }
          return true
        }
        """,
        is_function: true
      )
      |> upload("Put pictures and videos in the text", picture.(40))
      |> assert_has("#inlineCount", text: "1 failed")
      |> refute_has("#inlineResume")
      |> upload("Put pictures and videos in the text", picture.(41))
      |> assert_has("#inlineCount", text: "2 failed")
      |> evaluate("() => { XMLHttpRequest.prototype.send = window.realSend; return true }",
        is_function: true
      )
      |> assert_has("#inlineResume", text: "2 uploads did not arrive")
      |> click_button("#inlineResume button", "Resume all")
      |> assert_has("#inlineCount", text: "2 files")
      |> refute_has("#inlineCount", text: "failed")
      |> refute_has("#inlineResume")
    end

    # The same two can also leave at once: their markers go out of the
    # text, and nothing is sent.
    test "failed pictures in the text leave with one button", %{conn: conn} do
      picture = fn width ->
        path = Path.join(System.tmp_dir!(), "e2e-#{System.unique_integer([:positive])}.png")
        {:ok, black} = Vix.Vips.Operation.black(width, 20)
        :ok = Vix.Vips.Image.write_to_file(black, path)
        path
      end

      conn
      |> sign_in()
      |> click_button("New entry")
      |> assert_has(".ed-cm .cm-content")
      |> evaluate(
        """
        () => {
          XMLHttpRequest.prototype.send = function () {
            setTimeout(() => this.dispatchEvent(new Event("error")))
          }
          return true
        }
        """,
        is_function: true
      )
      |> upload("Put pictures and videos in the text", picture.(40))
      |> assert_has("#inlineCount", text: "1 failed")
      |> upload("Put pictures and videos in the text", picture.(41))
      |> assert_has("#inlineCount", text: "2 failed")
      |> click_button("#inlineResume button", "Remove all")
      |> refute_has("#inlineResume")
      |> refute_has("#inlineImgs [data-img-action=retry]")
      |> refute_has(".ed-cm .cm-content", text: "Upload failed")
    end

    # The word for the state used to blink, because the rule that makes
    # a presence dot pulse was written for the bare class the state word
    # also wears. A word that reads "Live" and then fades out reads
    # as a warning, and it is a fact. The dot still pulses: the probe
    # says so, so a rule that got deleted instead of narrowed is seen.
    @state_motion """
    () => {
      const word = getComputedStyle(document.querySelector("#stateWord")).animationName
      const probe = document.createElement("span")
      probe.className = "dot live"
      document.body.appendChild(probe)
      const dot = getComputedStyle(probe).animationName
      probe.remove()
      return [word, dot]
    }
    """

    test "the word for a live entry stands still, the presence dot pulses", %{conn: conn} do
      article = Texttile.ArticlesFixtures.published_post(title: "Out there")

      conn
      |> sign_in()
      |> open_editor(article.id)
      |> assert_has("#stateWord", text: "Live", exact: true)
      |> evaluate(@state_motion, [is_function: true], fn [word, dot] ->
        assert word == "none"
        assert dot == "pulse"
      end)
    end

    # The files in the text are a table, so the eye reads down a column
    # instead of hunting along a row. They were a flex row whose cells
    # each began where the cell before it ended, so no two rows lined
    # up and a long name pushed everything after it.
    @inline_columns """
    () => {
      const left = (selector) =>
        [...document.querySelectorAll(selector)].map(el => Math.round(el.getBoundingClientRect().left))
      return [left("#inlineImgs .nm"), left("#inlineImgs .raw")]
    }
    """

    test "the files in the text line up in columns", %{conn: conn} do
      %{id: id} =
        Texttile.ArticlesFixtures.published_post(
          title: "Two files",
          body: """
          One ![a](/uploads/images/pier.jpg) here.

          Two ![b](/uploads/images/a-much-longer-name-than-the-other-one.jpg) there.
          """
        )

      conn
      |> sign_in()
      |> open_editor(id)
      |> assert_has("#inlineCount", text: "2")
      |> evaluate(@inline_columns, [is_function: true], fn [names, raws] ->
        assert length(names) == 2
        assert length(raws) == 2
        assert Enum.uniq(names) == [hd(names)]
        assert Enum.uniq(raws) == [hd(raws)]
      end)
    end

    # An upload that stopped is a dead end without Retry and Remove,
    # and a running one without Cancel. On a phone the narrow grid used
    # to drop them into the 36px column of the thumbnail, where they
    # stood off the left edge of the screen.
    @stopped_actions """
    () => {
      const row = document.querySelector("#inlineImgs .inrow .act")
      const buttons = [...row.querySelectorAll("button")].map(b => b.getBoundingClientRect())
      return [row.getBoundingClientRect().width,
              Math.min(...buttons.map(b => b.left)),
              Math.max(...buttons.map(b => b.right)),
              window.innerWidth]
    }
    """

    @tag browser_context_opts: [viewport: %{width: 390, height: 844}]
    test "the way out of a stopped upload is on the screen of a phone", %{conn: conn} do
      %{id: id} =
        Texttile.ArticlesFixtures.published_post(
          title: "Stopped",
          body: "One ![Upload failed: pier.jpg]() here."
        )

      conn
      |> sign_in()
      |> open_editor(id)
      |> assert_has("#inlineImgs", text: "pier.jpg")
      |> evaluate(@stopped_actions, [is_function: true], fn [width, left, right, screen] ->
        assert width > 100
        assert left >= 0
        assert right <= screen
      end)
    end

    test "the share copy action sits in Details and holds the live lines", %{conn: conn} do
      article = Texttile.ArticlesFixtures.published_post(title: "Handed on")

      conn
      |> sign_in()
      |> open_editor(article.id)
      |> assert_has("#copyShare", text: "Copy link")
      |> evaluate(
        "() => document.querySelector('#shareLines')?.value || ''",
        [is_function: true],
        fn value ->
          assert value =~ "Handed on"
          assert value =~ Articles.public_path(article)
        end
      )
    end
  end

  describe "the phone's row of places" do
    @tag browser_context_opts: [viewport: %{width: 390, height: 844}]
    test "Text takes the writer back from Details", %{conn: conn} do
      body = Enum.map_join(1..40, "\n\n", &"Paragraph #{&1} of a long walk.")
      %{id: id} = Texttile.ArticlesFixtures.published_post(title: "Long", body: body)

      conn
      |> sign_in()
      |> open_editor(id)
      |> click("#jumpSettings")
      |> assert_has("#editorGrid[data-mpanel='settings']")
      |> assert_has("#edSlug")
      |> click("#ptabText")
      |> assert_has("#editorGrid[data-mpanel='text']")
      |> assert_has("#edTitle")
    end
  end
end
