require "../anchor/models"
require "../height/models"
require "../height/usecase"
require "../oyasumivr/models"
require "./models"

module Dashboard
  # 画面へ出す元になる、ある時点の状態。
  record State,
    # 高さの保護がいまどの段階にいるか。
    phase : Height::Usecase::Phase,
    mode : Height::Mode,
    # 測り始めてからトラッキングを失った回数。
    lost_count : Int32,
    # 手動で覚えた高さ。
    remembered_height : Float64?,
    oyasumivr : OyasumiVR::Status,
    # ボタンを押した結末。
    notice : String,
    # 新しいものを末尾に置く。
    history : Array(Height::Record),
    # 足の向きの固定。設定で無効にしている間は nil にする。
    anchor : AnchorState? = nil,
    # 足の固定方向。足の向きの固定を無効にしている間は nil にする。
    direction : DirectionState? = nil,
    # 足の固定方向を決めている間の内容。決める画面を使えない間は nil にする。
    aim : AimState? = nil

  # 足の向きの固定の、ある時点の状態。
  record AnchorState,
    link : Anchor::Link,
    anchored : Bool,
    mode : Anchor::Mode,
    # いま掛けている補正の角度（度）。腰と足の 2 段の合計である。
    correction_deg : Float64,
    # 横になるのを待っているか。「自動で固定」が入で、まだ固定していない間に真にする。
    waiting : Bool = false

  # 足の固定方向の、ある時点の状態。
  record DirectionState,
    # 保存してある向き（度）。決めていなければ nil。
    saved_deg : Float64?,
    # 横になったら自動で固定するか。
    auto_lie : Bool,
    # 固定の方式。完全固定の間は、決めた向きを使わない。
    mode : Anchor::Mode

  # 足の固定方向を決めている間の状態。
  record AimState,
    # 決めようとしている向き（度）。
    degrees : Float64,
    dirty : Bool,
    can_fit : Bool,
    body : Anchor::Body

  # 状態を、画面へ出す内容へ直す。
  #
  # 札はトラッキング、高さの保護、睡眠モードの順に並べる。
  class Presenter
    ACTION_REMEMBER = "action.remember_height"
    ACTION_RESTORE  = "action.restore_height"
    ACTION_ANCHOR   = "action.toggle_anchor"
    # 「自動で固定」の入と切を切り替える。
    ACTION_AUTO_LIE = "action.toggle_auto_lie"
    # 足の固定方向を決める画面の操作。
    ACTION_AIM_LEFT  = "aim.left"
    ACTION_AIM_RIGHT = "aim.right"
    ACTION_AIM_FIT   = "aim.fit"
    ACTION_AIM_RESET = "aim.reset"
    ACTION_AIM_SAVE  = "aim.save"

    def initialize(@translate : Proc(String, Hash(String, String), String))
    end

    # settings と bar は設定画面の中身である（settings.cr）。渡さなければ、設定のボタンを出さない。
    # guide は使い方のページの中身である（guide.cr）。渡さなければ、使い方のボタンを出さない。
    def snapshot(
      state : State, settings : Array(SettingsTab) = [] of SettingsTab, bar : SettingsBar = SettingsBar.new,
      guide : Array(GuideTab) = [] of GuideTab,
    ) : Snapshot
      Snapshot.new(
        note: "",
        cards: [tracking(state), height(state), anchor(state.anchor), sleep(state.oyasumivr)].compact,
        buttons: [
          Button.new(t("tray.menu.remember_height"), ACTION_REMEMBER),
          Button.new(t("tray.menu.restore_height"), ACTION_RESTORE),
          anchor_button(state.anchor),
        ].compact,
        notice: state.notice,
        # 新しいものを上に出す。
        rows: state.history.reverse.map { |record| row(record) },
        settings: settings,
        settings_bar: bar,
        guide: guide,
        direction: state.anchor ? direction(state.direction) : nil,
        aim: state.anchor ? aim(state.aim) : nil,
      )
    end

    # 足の固定方向の帯。
    private def direction(state : DirectionState?) : DirectionBand?
      return nil unless state

      saved = state.saved_deg
      value, tone = if saved
                      {t("dashboard.direction.saved", {"value" => Presenter.degrees(saved)}), Tone::Accent}
                    else
                      {t("dashboard.direction.unset"), Tone::Muted}
                    end
      detail = if state.mode.freeze?
                 t("dashboard.direction.detail_freeze")
               elsif state.auto_lie
                 t(saved ? "dashboard.direction.detail_auto_saved" : "dashboard.direction.detail_auto_unset")
               else
                 t(saved ? "dashboard.direction.detail_saved" : "dashboard.direction.detail_unset")
               end
      DirectionBand.new(
        title: t("dashboard.direction.title"),
        value: value,
        tone: tone,
        detail: detail,
        auto_label: t(state.auto_lie ? "dashboard.direction.auto_on" : "dashboard.direction.auto_off"),
        auto_on: state.auto_lie,
        set_label: t("dashboard.direction.set"),
        degrees: saved,
      )
    end

    # 足の固定方向を決める画面の内容。
    private def aim(state : AimState?) : AimPage?
      return nil unless state

      detail, tone = if state.dirty
                       {t("dashboard.aim.dirty"), Tone::Warn}
                     else
                       {t("dashboard.aim.saved"), Tone::Ok}
                     end
      head = state.body.head
      AimPage.new(
        degrees: state.degrees,
        value: Presenter.degrees(state.degrees),
        detail: detail,
        tone: tone,
        dirty: state.dirty,
        can_fit: state.can_fit,
        hips: Presenter.relative(head, state.body.hips),
        feet: Presenter.relative(head, state.body.feet),
      )
    end

    # 角度を画面に出す形へ直す。0 には符号を付けない。
    def self.degrees(value : Float64) : String
      rounded = value.round.to_i
      rounded == 0 ? "0" : "%+d" % rounded
    end

    # 頭から見た水平の位置。どちらかが読めなければ nil を返す。
    def self.relative(head : Anchor::Point?, point : Anchor::Point?) : {Float64, Float64}?
      return nil unless head && point && head.finite? && point.finite?

      {point.x - head.x, point.z - head.z}
    end

    private def t(key : String, vars = {} of String => String) : String
      @translate.call(key, vars)
    end

    private def tracking(state : State) : Card
      value, tone = case state.phase
                    in .idle?     then {t("dashboard.tracking.idle"), Tone::Muted}
                    in .tracking? then {t("dashboard.tracking.ok"), Tone::Ok}
                    in .lost?     then {t("dashboard.tracking.lost"), Tone::Warn}
                    in .settling? then {t("dashboard.tracking.settling"), Tone::Warn}
                    end
      Card.new(t("dashboard.tracking.title"), value, tone, t("dashboard.tracking.lost_count", {"count" => state.lost_count.to_s}))
    end

    private def height(state : State) : Card
      value, tone = case state.mode
                    in .off?     then {t("dashboard.height.off"), Tone::Muted}
                    in .observe? then {t("dashboard.height.observe"), Tone::Accent}
                    in .restore? then {t("dashboard.height.restore"), Tone::Ok}
                    end
      detail = if height = state.remembered_height
                 t("dashboard.height.remembered", {"value" => "%.2f" % height})
               else
                 t("dashboard.height.not_remembered")
               end
      Card.new(t("dashboard.height.title"), value, tone, detail)
    end

    # 足の向きの固定の札。設定で無効にしている間は出さない。
    private def anchor(state : AnchorState?) : Card?
      return nil unless state

      mode = state.mode.direction? ? t("dashboard.anchor.mode_direction") : t("dashboard.anchor.mode_freeze")
      value, tone, detail =
        case state.link
        in .unknown?
          {t("dashboard.anchor.unknown"), Tone::Muted, mode}
        in .missing?
          {t("dashboard.anchor.driver_missing"), Tone::Warn, t("dashboard.anchor.driver_missing_detail")}
        in .incompatible?
          {t("dashboard.anchor.driver_incompatible"), Tone::Ng, t("dashboard.anchor.driver_incompatible_detail")}
        in .ready?
          if state.anchored
            applied = state.mode.direction? ? t("dashboard.anchor.correction", {"value" => "%+.0f" % state.correction_deg}) : mode
            {t("dashboard.anchor.anchored"), Tone::Ok, applied}
          elsif state.waiting
            {t("dashboard.anchor.waiting"), Tone::Accent, t("dashboard.anchor.waiting_detail")}
          else
            {t("dashboard.anchor.released"), Tone::Muted, mode}
          end
        end
      Card.new(t("dashboard.anchor.title"), value, tone, detail)
    end

    private def anchor_button(state : AnchorState?) : Button?
      return nil unless state
      Button.new(state.anchored ? t("tray.menu.release_anchor") : t("tray.menu.anchor"), ACTION_ANCHOR)
    end

    private def sleep(status : OyasumiVR::Status) : Card
      value, tone = case status
                    in .disabled?  then {t("dashboard.sleep.disabled"), Tone::Muted}
                    in .not_found? then {t("dashboard.sleep.not_found"), Tone::Warn}
                    in .connected? then {t("dashboard.sleep.awake"), Tone::Muted}
                    in .asleep?    then {t("dashboard.sleep.asleep"), Tone::Ok}
                    end
      Card.new(t("dashboard.sleep.title"), value, tone, t("dashboard.sleep.source"))
    end

    private def row(record : Height::Record) : Row
      vars = {
        "delta"   => "%+.2f" % record.height_delta,
        "seconds" => record.lost_for.total_seconds.round.to_i.to_s,
      }
      label, tone, text = case record.outcome
                          in .unchanged?
                            {t("dashboard.record.lost"), Tone::Muted, t("dashboard.record.unchanged", vars)}
                          in .observed?
                            {t("dashboard.record.observed"), Tone::Accent, t("dashboard.record.observed_text", vars)}
                          in .corrected?
                            {t("dashboard.record.corrected"), Tone::Ok, t("dashboard.record.corrected_text", vars)}
                          in .not_sleeping?
                            {t("dashboard.record.observed"), Tone::Accent, t("dashboard.record.not_sleeping", vars)}
                          in .out_of_range?
                            {t("dashboard.record.skipped"), Tone::Warn, t("dashboard.record.out_of_range", vars)}
                          in .no_baseline?
                            {t("dashboard.record.lost"), Tone::Muted, t("dashboard.record.no_baseline", vars)}
                          in .write_failed?
                            {t("dashboard.record.failed"), Tone::Ng, t("dashboard.record.write_failed", vars)}
                          in .gave_up?
                            {t("dashboard.record.failed"), Tone::Ng, t("dashboard.record.gave_up", vars)}
                          end
      Row.new(record.at, label, tone, text)
    end
  end
end
