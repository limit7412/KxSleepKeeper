require "../anchor/models"
require "../driver/models"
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
    aim : AimState? = nil,
    # ドライバの導入の様子。読めない間は nil にする。
    driver : DriverState? = nil,
    # 本体の更新の様子。更新のページを出さない間は nil にする。
    update : UpdateState? = nil

  # 本体の更新が、いまどこまで進んでいるか。
  enum UpdatePhase
    # まだ確認していない。
    Unchecked
    # 確認している最中である。
    Checking
    # 実行中の版が最新である。
    UpToDate
    # 新しい版が出ており、ダウンロードできる。
    Available
    # 新しい版が出ているが、実行ファイルが添付されていないか、照合に使う値が無い。
    NoAsset
    # ダウンロードしている最中である。
    Downloading
    # ダウンロードと照合が済んでいる。何もしなければ次の起動で置き換わる。
    Staged
    # リリースの一覧を取れなかった。
    Unreachable
    # 一覧を集めきれず、最新かどうかを言い切れない。
    Incomplete
    # 実行中の版を比べられない。手元でビルドした版がこれにあたる。
    Unknown
    # 置き換えに失敗し、実行ファイルが正規のパスに無い。
    Broken
  end

  # 本体の更新の、ある時点の状態。
  record UpdateState,
    phase : UpdatePhase,
    # 実行中の版。
    version : String,
    # 追っているチャンネル（stable か test）。
    channel : String,
    # 見つけた、またはダウンロードした版のタグ。無ければ nil。
    tag : String? = nil,
    # 自動の確認を行っているか。
    auto_check : Bool = true,
    # 今のチャンネルの確認が最後に終わった時刻。まだなら nil。
    checked_at : Time? = nil,
    # 確認、ダウンロード、適用の結末。
    notice : String = ""

  # ドライバの導入の、ある時点の状態。
  record DriverState,
    status : Driver::Status,
    # 動いているドライバとつながっているか。足の向きの固定を無効にしている間は Unknown のままである。
    link : Anchor::Link,
    # SteamVR につながっているか。
    steamvr : Bool,
    # 本体の版。
    version : String,
    # 導入や取り外しの結末。
    notice : String = ""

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
    body : Anchor::Body,
    # コントローラーで向きを決めている最中か。
    steering : Bool = false,
    # 向きを動かすボタンが、トリガーではなくグリップか。長押しのボタンがトリガーのときに真になる。
    grip : Bool = false

  # 状態を、画面へ出す内容へ直す。
  #
  # 上の札には、どの機能にも関わるトラッキングと睡眠モードを並べる。
  # その下は機能ごとの区画に分け、高さの保護、足アンカーの順に並べる。
  class Presenter
    ACTION_REMEMBER = "action.remember_height"
    ACTION_RESTORE  = "action.restore_height"
    # 覚えた高さを忘れる。
    ACTION_FORGET = "action.forget_height"
    # 高さの「自動で復元」の入と切を切り替える。
    ACTION_AUTO_RESTORE = "action.toggle_auto_restore"
    ACTION_ANCHOR       = "action.toggle_anchor"
    # 「自動で固定」の入と切を切り替える。
    ACTION_AUTO_LIE = "action.toggle_auto_lie"
    # 足の固定方向を決める画面の操作。
    ACTION_AIM_LEFT  = "aim.left"
    ACTION_AIM_RIGHT = "aim.right"
    ACTION_AIM_FIT   = "aim.fit"
    ACTION_AIM_RESET = "aim.reset"
    ACTION_AIM_SAVE  = "aim.save"
    # コントローラーで向きを決めるのを、始めるか、やめる。
    ACTION_AIM_STEER = "aim.steer"
    # ドライバのページの操作。
    ACTION_DRIVER_INSTALL = "driver.install"
    ACTION_DRIVER_REMOVE  = "driver.remove"
    # 更新のページの操作。
    ACTION_UPDATE_CHECK    = "update.check"
    ACTION_UPDATE_DOWNLOAD = "update.download"
    ACTION_UPDATE_APPLY    = "update.apply"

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
        cards: [tracking(state), sleep(state.oyasumivr)],
        sections: [height_section(state), anchor_section(state)].compact,
        notice: state.notice,
        # 新しいものを上に出す。
        rows: state.history.reverse.map { |record| row(record) },
        settings: settings,
        settings_bar: bar,
        guide: guide,
        aim: state.anchor ? aim(state.aim) : nil,
        driver: driver(state.driver),
        update: update(state.update),
      )
    end

    # 更新のページの内容。
    private def update(state : UpdateState?) : UpdatePanel?
      return nil unless state

      phase = state.phase
      vars = {"version" => state.tag || ""}
      value, tone, detail = update_summary(phase, vars)
      busy = phase.checking? || phase.downloading?
      next_label, next_action, can_next =
        case phase
        when .staged?      then {t("dashboard.update.apply"), ACTION_UPDATE_APPLY, true}
        when .downloading? then {t("dashboard.update.downloading_button"), ACTION_UPDATE_DOWNLOAD, false}
        else                    {t("dashboard.update.download"), ACTION_UPDATE_DOWNLOAD, phase.available?}
        end

      UpdatePanel.new(
        value: value,
        tone: tone,
        detail: detail,
        lines: [
          t("dashboard.update.current", {"value" => state.version}),
          t("dashboard.update.channel", {"value" => t("settings.choice.update_channel.#{state.channel}")}),
          t(state.auto_check ? "dashboard.update.auto_on" : "dashboard.update.auto_off"),
          update_checked(state.checked_at),
        ],
        notes: [t("dashboard.update.note_flow"), t("dashboard.update.note_restart"), t("dashboard.update.note_settings")],
        check_label: t(phase.checking? ? "dashboard.update.checking_button" : "dashboard.update.check"),
        # 実行ファイルが無い間は確認もさせない。見つけても進める先が無い。
        can_check: !busy && !phase.broken?,
        next_label: next_label,
        next_action: next_action,
        can_next: can_next,
        restarts: phase.staged?,
        attention: phase.available? || phase.staged?,
        notice: state.notice,
      )
    end

    private def update_checked(at : Time?) : String
      return t("dashboard.update.checked_never") unless at

      t("dashboard.update.checked_at", {"value" => at.to_s("%m-%d %H:%M")})
    end

    # 更新の進み具合を、見出し、良し悪し、添える 1 行へ直す。
    private def update_summary(phase : UpdatePhase, vars : Hash(String, String)) : {String, Tone, String}
      case phase
      in .unchecked?
        {t("dashboard.update.unchecked"), Tone::Muted, t("dashboard.update.unchecked_detail")}
      in .checking?
        {t("dashboard.update.checking"), Tone::Muted, t("dashboard.update.checking_detail")}
      in .up_to_date?
        {t("dashboard.update.up_to_date"), Tone::Ok, t("dashboard.update.up_to_date_detail")}
      in .available?
        {t("dashboard.update.available", vars), Tone::Accent, t("dashboard.update.available_detail")}
      in .no_asset?
        {t("dashboard.update.available", vars), Tone::Warn, t("dashboard.update.no_asset_detail")}
      in .downloading?
        {t("dashboard.update.downloading", vars), Tone::Accent, t("dashboard.update.downloading_detail")}
      in .staged?
        {t("dashboard.update.staged", vars), Tone::Ok, t("dashboard.update.staged_detail")}
      in .unreachable?
        {t("dashboard.update.unreachable"), Tone::Warn, t("dashboard.update.unreachable_detail")}
      in .incomplete?
        {t("dashboard.update.incomplete"), Tone::Warn, t("dashboard.update.incomplete_detail")}
      in .unknown?
        {t("dashboard.update.unknown"), Tone::Muted, t("dashboard.update.unknown_detail")}
      in .broken?
        {t("dashboard.update.broken"), Tone::Ng, t("dashboard.update.broken_detail")}
      end
    end

    # ドライバのページの内容。
    private def driver(state : DriverState?) : DriverPanel?
      return nil unless state

      status = state.status
      value, tone, detail = driver_summary(state)
      lines = [t("dashboard.driver.version", {"value" => state.version})]
      if path = status.path
        lines << t("dashboard.driver.path", {"value" => path})
      end

      # 導入できない理由があれば、それを先に出す。
      detail = t("dashboard.driver.not_bundled") unless status.bundled
      detail = t("dashboard.driver.steamvr_not_found") unless status.steamvr_found

      DriverPanel.new(
        value: value,
        tone: tone,
        detail: detail,
        lines: lines,
        notes: [t("dashboard.driver.note_restart"), t("dashboard.driver.note_recover")],
        install_label: t(driver_install_key(status.registration)),
        can_install: status.bundled && status.steamvr_found && !status.registration.current?,
        remove_label: t("dashboard.driver.remove"),
        can_remove: status.steamvr_found && !status.registration.none?,
        notice: state.notice,
      )
    end

    private def driver_install_key(registration : Driver::Registration) : String
      case registration
      in .none?              then "dashboard.driver.install"
      in .current?           then "dashboard.driver.installed"
      in .stale?, .external? then "dashboard.driver.update"
      end
    end

    # ドライバの状態を、見出し、良し悪し、添える 1 行へ直す。
    #
    # 登録の様子と、動いているドライバとのつながりを合わせて見る。
    # 登録は次の起動から働くもので、つながりはいま動いているものを表す。2 つが食い違う間は、再起動を待っている。
    private def driver_summary(state : DriverState) : {String, Tone, String}
      status = state.status
      case status.registration
      in .none?
        if status.restart_pending
          {t("dashboard.driver.removed"), Tone::Warn, t("dashboard.driver.removed_detail")}
        else
          {t("dashboard.driver.none"), Tone::Muted, t("dashboard.driver.none_detail")}
        end
      in .stale?
        {t("dashboard.driver.stale"), Tone::Warn, t("dashboard.driver.stale_detail")}
      in .external?
        case state.link
        in .ready?        then {t("dashboard.driver.ready"), Tone::Ok, t("dashboard.driver.external_detail")}
        in .incompatible? then {t("dashboard.driver.incompatible"), Tone::Ng, t("dashboard.driver.incompatible_detail")}
        in .unknown?, .missing?
          {t("dashboard.driver.registered"), Tone::Muted, t("dashboard.driver.external_detail")}
        end
      in .current?
        driver_current(state)
      end
    end

    private def driver_current(state : DriverState) : {String, Tone, String}
      waiting = {t("dashboard.driver.waiting"), Tone::Warn, t("dashboard.driver.waiting_detail")}
      case state.link
      in .ready?
        # 動いているのは入れ替える前の版である。通信の形式が同じなので、そのまま使える。
        return {t("dashboard.driver.ready"), Tone::Ok, t("dashboard.driver.ready_pending_detail")} if state.status.restart_pending

        {t("dashboard.driver.ready"), Tone::Ok, t("dashboard.driver.ready_detail")}
      in .incompatible?
        waiting
      in .missing?
        # SteamVR が動いているのに応答が無い。登録したあと、まだ起動し直していない。
        state.steamvr ? waiting : {t("dashboard.driver.registered"), Tone::Muted, t("dashboard.driver.registered_detail")}
      in .unknown?
        return waiting if state.status.restart_pending

        {t("dashboard.driver.registered"), Tone::Muted, t("dashboard.driver.registered_detail")}
      end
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

      detail, tone = if state.steering
                       {t("dashboard.aim.steering"), Tone::Warn}
                     elsif state.dirty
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
        steering: state.steering,
        note: t(state.grip ? "dashboard.aim.note_grip" : "dashboard.aim.note"),
        steer_label: t(state.steering ? "dashboard.aim.steer_stop" : "dashboard.aim.steer_start"),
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

    # 高さの保護の区画。自動の復元の切り替え、記憶、復元、記憶の削除の順にボタンを並べる。
    private def height_section(state : State) : Section
      Section.new(height(state), [
        auto_restore_button(state.mode),
        Button.new(t("dashboard.button.remember"), ACTION_REMEMBER),
        Button.new(t("dashboard.button.restore"), ACTION_RESTORE),
        # 忘れるものが無い間は押せなくする。
        Button.new(t("dashboard.button.forget"), ACTION_FORGET, enabled: !state.remembered_height.nil?),
      ])
    end

    # 足アンカーの区画。設定で無効にしている間は出さない。
    private def anchor_section(state : State) : Section?
      card = anchor(state.anchor, state.driver)
      button = anchor_button(state.anchor)
      return nil unless card && button

      Section.new(card, [button], direction(state.direction))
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
    #
    # ドライバが応答しない間は、登録の様子に合わせて、次に行うことを添える。
    private def anchor(state : AnchorState?, driver : DriverState? = nil) : Card?
      return nil unless state

      registration = driver.try(&.status.registration)
      mode = state.mode.direction? ? t("dashboard.anchor.mode_direction") : t("dashboard.anchor.mode_freeze")
      value, tone, detail =
        case state.link
        in .unknown?
          {t("dashboard.anchor.unknown"), Tone::Muted, mode}
        in .missing?
          if registration.nil?
            {t("dashboard.anchor.driver_missing"), Tone::Warn, t("dashboard.anchor.driver_missing_detail")}
          elsif registration.none?
            {t("dashboard.anchor.driver_missing"), Tone::Warn, t("dashboard.anchor.driver_install_hint")}
          else
            {t("dashboard.anchor.driver_waiting"), Tone::Warn, t("dashboard.anchor.driver_waiting_detail")}
          end
        in .incompatible?
          if registration.try(&.current?)
            {t("dashboard.anchor.driver_waiting"), Tone::Warn, t("dashboard.anchor.driver_waiting_detail")}
          elsif registration
            {t("dashboard.anchor.driver_incompatible"), Tone::Ng, t("dashboard.anchor.driver_update_hint")}
          else
            {t("dashboard.anchor.driver_incompatible"), Tone::Ng, t("dashboard.anchor.driver_incompatible_detail")}
          end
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

    # 高さの「自動で復元」の入と切。入のときは塗って、働いていることを見分けられるようにする。
    private def auto_restore_button(mode : Height::Mode) : Button
      on = mode.restore?
      Button.new(t(on ? "dashboard.height.auto_on" : "dashboard.height.auto_off"), ACTION_AUTO_RESTORE, primary: on)
    end

    # 足の向きの固定と解除。固定している間は塗って、文言を読まなくても固定中と見分けられるようにする。
    private def anchor_button(state : AnchorState?) : Button?
      return nil unless state
      label = state.anchored ? t("dashboard.button.release_anchor") : t("dashboard.button.anchor")
      Button.new(label, ACTION_ANCHOR, primary: state.anchored)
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
                          in .moved?
                            {t("dashboard.record.skipped"), Tone::Muted, t("dashboard.record.moved", vars)}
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
