defmodule TexttileWeb.E2E.CommentsFlowTest do
  use TexttileWeb.E2E

  alias Texttile.Articles

  test "a reader comments, confirms by mail, the admin reads and deletes", %{conn: conn} do
    article = published_post(title: "Harbor mornings", body: "Fog over the pier.")

    # Mails from the server processes land in this test process.

    # The reader writes. The comment waits, visible only to its reader.
    conn
    |> open_page(Articles.public_path(article))
    |> assert_visible_text("#comments", "Post a comment")
    |> refute_has(by_css("#comment-count"))
    |> fill(by_label("Name"), "Grandma Christel")
    |> fill(by_css("#comment-email"), "christel@example.org")
    |> fill(by_label("Comment", exact: true), "More of the dog, please.")
    # no age_form here: this one send goes the way a reader's does, the
    # page's script draws the stamp and holds the send until the time
    # trap is satisfied
    |> click(button("Post comment"))
    |> assert_visible_text("#comment-note", "Sent. Follow the link in your mail", timeout: 8000)
    |> assert_visible_text("#comments", "waiting for your confirmation")

    # The mailed link publishes the comment for everybody.
    assert_receive {:email, %Swoosh.Email{} = mail}, 2000
    assert mail.to == [{"Grandma Christel", "christel@example.org"}]
    [link] = Regex.run(~r"http://[^\s]+/comments/confirm/[^\s]+", mail.text_body)

    conn
    |> visit(link)
    |> assert_has(by_css("#comments h2") |> filter(has_text: "1 comment"))
    |> assert_visible_text("#comments", "More of the dog, please.")
    # the server writes the day, the browser adds the hour in its zone
    |> assert_visible_text("#comments time", " at ")
    |> refute_has(by_css("#comments .wait"))

    # The admin area: the overview carries it, its jump opens the
    # text's tab, Delete takes it out.
    conn
    |> sign_in()
    |> open("/admin/comments")
    # nothing waits any more, so the filter for it leaves the row
    |> refute_has(by_css("#commentFilter a[data-f='waiting']"))
    |> assert_visible_text("#commentsList", "Grandma Christel")
    |> click(link("Harbor mornings"))
    |> assert_visible_text("#tp-comments", "More of the dog, please.")
    |> click(by_css(".cmt-more-btn"))
    |> click(button("Delete"))
    |> assert_visible_text("#dialog", "Delete the comment of Grandma Christel?")
    |> click(button("Delete the comment"))
    |> assert_visible_text("#tp-comments", "No comments yet.")

    assert Texttile.Comments.status_counts()["all"] == 0
  end

  test "an admin releases one comment, rewrites it, trashes it and takes it back", %{conn: conn} do
    article = published_post(title: "Harbor mornings", body: "Fog over the pier.")

    # A reader wrote and never touched the mail. The form itself is the
    # test above; this one starts where that one ends, and it knocks on
    # nothing, so it never spends the rate limit a browser test running
    # beside it is about to need.
    {:ok, _} =
      Texttile.Comments.post(
        article,
        %{
          "name" => "Grandma Christel",
          "email" => "christel@example.org",
          "website" => "https://christel.example.org/garden",
          "body" => "More of the dog, please."
        },
        confirm_url: &"http://localhost/comments/confirm/#{&1}"
      )

    # Nobody sees it while it waits, not even the count.
    session =
      conn
      |> open_page(Articles.public_path(article))
      |> refute_has(by_css("#comments") |> filter(has_text: "More of the dog, please."))
      |> refute_has(by_css("#comment-count"))

    # The admin lets this one comment through, and the text carries it.
    session =
      session
      |> sign_in()
      |> open("/admin/comments")
      |> assert_visible_text("#commentsList", "Unconfirmed")
      # the website link carries no ::before decoration
      |> assert_script(
        "() => getComputedStyle(document.querySelector('#commentsList a.cmt-web'), '::before').content",
        &assert(&1 == "none", "website link carries ::before #{inspect(&1)}")
      )
      |> click(button("Approve"))
      |> refute_has(by_css("#commentsList .wait"))
      |> open_page(Articles.public_path(article))
      |> assert_visible_text("#comment-count", "1 comment")
      |> refute_has(by_css("#comments") |> filter(has_text: "waiting for your confirmation"))

    # And rewrites the words the reader sent.
    session =
      session
      |> open("/admin/comments")
      |> click(by_css(".cmt-more-btn"))
      |> click(button("Edit"))
      |> fill(by_label("The words of the comment"), "Less of the dog, please.")
      |> click(button("Save"))
      |> assert_visible_text("#commentsList", "Less of the dog, please.")
      |> assert_visible_text("#commentsList", "edited")
      |> open_page(Articles.public_path(article))
      |> assert_visible_text("#comments", "Less of the dog, please.")
      |> refute_has(by_css("#comments") |> filter(has_text: "More of the dog, please."))

    # Delete is the trash now: out of the text, kept in the admin area.
    session =
      session
      |> open("/admin/comments")
      |> click(by_css(".cmt-more-btn"))
      |> click(by_css("#commentsList button") |> filter(has_text: "Delete"))
      |> click(button("Delete the comment"))
      |> refute_has(by_css("#commentsList") |> filter(has_text: "Less of the dog, please."))
      |> open_page(Articles.public_path(article))
      |> refute_has(by_css("#comments") |> filter(has_text: "Less of the dog, please."))

    # And the way back puts it exactly where it stood.
    session
    |> open("/admin/comments")
    |> click(by_css("#commentFilter a[data-f='trash']") |> filter(has_text: "Trash"))
    |> assert_visible_text("#commentsList", "Less of the dog, please.")
    |> assert_visible_text("#commentsList", "goes for good")
    |> click(by_css("#commentsList button") |> filter(has_text: "Restore"))
    |> assert_visible_text("#commentsList", "No comments here.")
    |> open_page(Articles.public_path(article))
    |> assert_visible_text("#comment-count", "1 comment")
    |> assert_visible_text("#comments", "Less of the dog, please.")

    assert Texttile.Comments.status_counts()["all"] == 1
    assert Texttile.Comments.status_counts()["trash"] == 0
  end

  @tag Playwright.Test.use(viewport: %{width: 390, height: 844})
  test "a step of the pager lands on the top of the next comments", %{conn: conn} do
    article = published_post()

    # two full pages: a short second one would pull the scroll up by itself
    Texttile.CommentsFixtures.wave!(article, 50)

    conn
    |> sign_in()
    |> open("/admin/comments?status=waiting")
    |> run_script("() => window.scrollTo(0, document.body.scrollHeight)")
    |> click(by_css("#next-page"))
    |> assert_visible_text("#commentsList", "Words 25")
    # LiveView jumps to the anchor a frame after the new rows are in, so
    # the check waits for the jump instead of reading the position once;
    # a page that never jumps still fails
    |> assert_script(
      "() => document.querySelector('#commentFilter').getBoundingClientRect().top >= 0",
      &assert(&1 == true)
    )
  end

  test "an admin ticks some, then clears a whole wave into the trash", %{conn: conn} do
    article = published_post()

    Texttile.CommentsFixtures.wave!(article, 30)

    conn
    |> sign_in()
    |> open("/admin/comments?status=waiting")
    |> click(by_css("#toggleSelect"))
    |> assert_visible_text("#commentTools", "Select all")
    |> assert_visible_text("#bulk-delete", "Delete all 30")
    |> click(by_css("#selectAll"))
    |> assert_visible_text("#commentTools", "30 selected")
    |> assert(count(by_css("#commentsList .cmt.on"), 25))
    # a box the browser ticked and the server took back shows as empty
    |> click(by_css("#commentsList .cmt:first-child input[type=checkbox]"))
    |> assert_visible_text("#commentTools", "29 selected")
    |> assert(count(by_css("#commentsList .cmt.on"), 24))
    |> refute(checked(by_css("#commentsList .cmt:first-child input")))
    |> refute(checked(by_css("#selectAll")))
    |> click(button("Delete 29"))
    |> assert_visible_text("#dialog", "Delete 29 comments?")
    |> click(by_css("#dialog-ok"))
    |> assert_visible_text("#commentFilter a[data-f='trash']", "29")
    |> click(by_css("#toggleSelect"))
    |> assert_visible_text("#commentTools", "Select all")
    |> assert_visible_text("#bulk-delete", "Delete all 1")

    assert Texttile.Comments.status_counts()["trash"] == 29
  end

  test "an admin comments under their own name, and the list counts it", %{conn: conn, kb: kb} do
    {:ok, user} = Texttile.Accounts.update_display_name(kb, "Katharina")
    article = published_post(title: "Harbor mornings", body: "Fog over the pier.")

    session = conn |> sign_in() |> open_page(Articles.public_path(article))

    # The account answers who is writing: the form asks for the words.
    session
    |> assert_visible_text("#comment-as", "Katharina")
    |> refute_has(by_css("#comment-name"))
    |> assert_visible_text("#comments", "You are signed in")
    |> fill(by_label("Comment", exact: true), "Writing under my own name.")
    |> click(button("Post comment"))
    # No link to follow: it stands under the text at once.
    |> assert_visible_text("#comment-count", "1 comment")
    |> assert_visible_text("#comments", "Writing under my own name.")
    |> refute_has(by_css("#comments") |> filter(has_text: "waiting for your confirmation"))

    # And the count travels to the reader's list.
    session
    |> open_page("/blog")
    |> assert_visible_text("#texts", "1 comment")

    assert [comment] = Texttile.Comments.for_article(article.id)
    assert comment.user_id == user.id
  end

  # The box under the form. The browser keeps the three fields, and the
  # next entry the reader opens starts filled in.
  test "the box fills the form in on the next entry", %{conn: conn} do
    one = published_post(title: "Harbor mornings", slug: "harbor-mornings")
    two = published_post(title: "Fog again", slug: "fog-again")

    session =
      conn
      |> open_page(Articles.public_path(one))
      |> fill(by_label("Name"), "Grandma Christel")
      |> fill(by_css("#comment-email"), "christel@example.org")
      |> fill(by_label("Comment", exact: true), "More of the dog, please.")
      |> check(by_label("Remember me on this device"))
      |> age_form({:comment, one.id})
      |> click(button("Post comment"))
      |> assert_visible_text("#comment-note", "Sent.")

    session
    |> open_page(Articles.public_path(two))
    |> assert_has(by_css("#comment-name[value='Grandma Christel']"))
    |> assert_has(by_css("#comment-email[value='christel@example.org']"))
  end

  # DESIGN.md rule 7: the actions close the row at its right edge, so
  # their menu opens leftward and stays on a phone's screen.
  test "a comment's more menu opens inside a phone's screen", %{conn: conn} do
    Texttile.CommentsFixtures.wave!(published_post(), 1)

    conn
    |> sign_in()
    |> set_viewport_size(%{width: 390, height: 844})
    |> open("/admin/comments")
    |> click(by_css(".cmt-more summary"))
    |> assert_script(
      "() => { const r = document.querySelector('.cmt-more[open] .cmt-more-pop').getBoundingClientRect(); return r.left >= 0 && r.right <= innerWidth }",
      &assert(&1 == true, "the menu leaves the screen")
    )
  end
end
