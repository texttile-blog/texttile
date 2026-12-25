defmodule TexttileWeb.SiteHTMLTest do
  # the sizes a picture offers the lightbox read the Images setting
  use Texttile.DataCase, async: false

  alias TexttileWeb.CoreComponents
  alias TexttileWeb.SiteHTML

  describe "lead/1" do
    test "takes the first real paragraph, skipping headings and lone images" do
      body = "# A heading\n\n![alt](/uploads/images/a.jpg)\n\nThe real opening line.\n\nMore."
      assert SiteHTML.lead(%{body: body}) == "The real opening line. More."
    end

    test "reads over the blank lines, so a short first paragraph fills the card" do
      body = "So, the way home.\n\nThe plane left at seven.\n\nWe slept all the way."

      assert SiteHTML.lead(%{body: body}) ==
               "So, the way home. The plane left at seven. We slept all the way."
    end

    test "drops the markers of headings, lists, quotes and rules" do
      body = """
      # Day one

      - the pier
      - the boat

      > It rained.

      ---

      1. Then the train.
      """

      assert SiteHTML.lead(%{body: body}) == "the pier the boat It rained. Then the train."
    end

    test "strips the markdown and keeps the words" do
      body =
        "We **walked** to the [pier](https://example.org) at `dawn`, ![](/uploads/x.jpg) quietly."

      assert SiteHTML.lead(%{body: body}) == "We walked to the pier at dawn, quietly."
    end

    test "cuts at a word before 160 characters and marks the cut" do
      body = String.duplicate("seven letters\n\n", 20)
      lead = SiteHTML.lead(%{body: body})

      assert String.ends_with?(lead, "…")
      assert String.length(lead) <= 161
      refute lead =~ "letter…"
    end

    test "a cut after a comma leaves the comma out of the ellipsis" do
      body = String.duplicate("flour, ", 40)
      lead = SiteHTML.lead(%{body: body})

      assert String.ends_with?(lead, "flour…")
    end

    test "a cut after a sentence ends in the ellipsis alone" do
      body = String.duplicate("Well. ", 40)

      assert SiteHTML.lead(%{body: body}) |> String.ends_with?("Well. Well…")
    end

    test "an umlaut lead under the limit keeps its last word" do
      body = String.duplicate("über ", 30) |> String.trim()
      assert String.length(body) == 149
      assert SiteHTML.lead(%{body: body}) == body
    end

    test "an empty body gives an empty lead" do
      assert SiteHTML.lead(%{body: ""}) == ""
      assert SiteHTML.lead(%{body: "# Only a heading"}) == ""
    end
  end

  describe "entry_count/2" do
    test "speaks of all entries, or of the found part" do
      assert CoreComponents.entry_count(1, 1) == "1 entry"
      assert CoreComponents.entry_count(3, 3) == "3 entries"
      assert CoreComponents.entry_count(2, 5) == "2 of 5"
      assert CoreComponents.entry_count(0, 5) == "0 of 5"
    end
  end

  describe "format_date/1" do
    test "writes the date the way the reader pages speak" do
      assert SiteHTML.format_date(~D[2026-07-02]) == "2 July 2026"
      assert SiteHTML.format_date(nil) == ""
    end
  end

  describe "comment_when/1 and comment_heading/1" do
    test "a comment of this year goes without the year, an older one with it" do
      this_year = DateTime.new!(Date.new!(Date.utc_today().year, 7, 2), ~T[10:00:00])
      last_year = DateTime.new!(Date.new!(Date.utc_today().year - 1, 7, 2), ~T[10:00:00])

      assert SiteHTML.comment_when(this_year) == "2 July"
      assert SiteHTML.comment_when(last_year) == "2 July #{Date.utc_today().year - 1}"
    end

    test "the heading counts, and says the word while there is nothing to count" do
      assert SiteHTML.comment_heading(0) == "Comments"
      assert SiteHTML.comment_heading(1) == "1 comment"
      assert SiteHTML.comment_heading(3) == "3 comments"
    end
  end

  describe "body_html/1" do
    test "inline pictures travel as the reading-column rendition" do
      html =
        %{body: "![The pier](/uploads/images/pier.jpg)"}
        |> SiteHTML.body_html()
        |> Phoenix.HTML.safe_to_string()

      assert html =~ ~s(src="/renditions/1320/images/pier.jpg")
      refute html =~ ~s(src="/uploads/)

      # Offer the lightbox the default reader size.
      assert html =~
               ~s(data-srcset="/renditions/max/images/pier.jpg 1320w")
    end
  end

  describe "gallery_wrap/1, gallery_shape/1 and gallery_size/1" do
    # a tile carries more than this, but the shape only counts them
    defp tiles(count), do: for(index <- 1..count//1, do: %{id: index})

    test "three or fewer keep the reading column: one fills it, two halve it, three third it" do
      for count <- 1..3 do
        assert SiteHTML.gallery_wrap(tiles(count)) == "wrap narrow"
        assert SiteHTML.gallery_shape(tiles(count)) == "gal-#{count}"
      end
    end

    test "four and more leave the column for the wide grid" do
      for count <- 4..6 do
        assert SiteHTML.gallery_wrap(tiles(count)) == "wrap"
      end
    end

    test "the wide grid names how its last row closes, so no tile stands alone" do
      assert SiteHTML.gallery_shape(tiles(4)) == "gal-many gal-r1"
      assert SiteHTML.gallery_shape(tiles(5)) == "gal-many gal-r2 gal-odd"
      assert SiteHTML.gallery_shape(tiles(6)) == "gal-many"
      assert SiteHTML.gallery_shape(tiles(7)) == "gal-many gal-r1 gal-odd"
    end

    test "a tile that takes a whole or half row comes at the reading size" do
      # five: the first two share a row on a desk, the first fills a phone's row
      assert Enum.map(0..4, &SiteHTML.gallery_size(tiles(5), &1)) ==
               [:reading, :reading, :card, :card, :card]

      # four: two rows of two on a desk
      assert Enum.map(0..3, &SiteHTML.gallery_size(tiles(4), &1)) ==
               [:reading, :reading, :reading, :reading]

      # six: rows of three, an even count on a phone
      assert Enum.uniq(Enum.map(0..5, &SiteHTML.gallery_size(tiles(6), &1))) == [:card]
    end

    test "a picture alone fills the column, so it comes at the reading size" do
      assert SiteHTML.gallery_size(tiles(1)) == :reading
      assert SiteHTML.gallery_size(tiles(2)) == :card
      assert SiteHTML.gallery_size(tiles(9)) == :card
    end
  end
end
