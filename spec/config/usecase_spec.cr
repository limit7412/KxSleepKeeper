require "../spec_helper"

private def usecase(stored : String? = nil)
  repository = Fakes::ConfigRepository.new(stored)
  {Config::Usecase.new(repository), repository}
end

describe Config::Usecase do
  describe "読めなかった設定ファイルの扱い" do
    # 既定値で書き戻すと、利用者が直す前に設定ごと内容を失う。
    it "読めていない間は自動の保存で書き出さず、反映だけを行う" do
      target, repository = usecase(stored: "{ broken")
      target.load.should_not be_empty
      target.readable?.should be_false
      before = repository.save_count

      target.save(target.current.with_steamvr(true, "C:/KxSleepKeeper.exe")).should be_empty

      repository.save_count.should eq before
      target.current.steamvr.auto_launch_registered.should be_true
    end

    it "設定画面からの保存は読めていなくても書き出す" do
      target, repository = usecase(stored: "{ broken")
      target.load
      before = repository.save_count

      target.save(Config::Root.default, overwrite_unreadable: true).should be_empty

      repository.save_count.should eq before + 1
      target.readable?.should be_true
    end
  end

  describe "#load" do
    it "設定ファイルが無ければ初期設定を書き出す" do
      target, repository = usecase
      target.load.should be_empty

      repository.save_count.should eq 1
      target.current.log_level.should eq "info"
    end

    it "壊れた JSON では直前の有効な設定を維持する" do
      target, _ = usecase(%({"steamvr": ))
      before = target.current

      errors = target.load

      errors.should_not be_empty
      target.current.should be before
    end
  end

  describe "#reload" do
    it "不正な設定を読んだら直前の有効な設定を維持する" do
      target, repository = usecase(Config::Root.default.to_json)
      target.load
      applied = [] of Config::Root
      target.on_apply = ->(root : Config::Root) { applied << root; nil }

      repository.stored = %({"log_level": "verbose"})
      errors = target.reload

      errors.should_not be_empty
      applied.should be_empty
      target.current.log_level.should eq "info"
    end
  end

  describe "#save" do
    it "検証を通った設定だけを保存し、スナップショットを差し替える" do
      target, repository = usecase(Config::Root.default.to_json)
      target.load
      applied = [] of Config::Root
      target.on_apply = ->(root : Config::Root) { applied << root; nil }

      updated = Config::Root.default
      updated.log_level = "debug"

      target.save(updated).should be_empty
      applied.size.should eq 1
      target.current.log_level.should eq "debug"
      repository.save_count.should eq 1
    end

    it "保存しても、それ以前に取り出したスナップショットは変わらない" do
      target, _ = usecase(Config::Root.default.to_json)
      target.load
      before = target.current

      updated = Config::Root.default
      updated.log_level = "debug"
      target.save(updated).should be_empty

      before.log_level.should eq "info"
      target.current.should_not be before
    end

    it "検証エラーがあるときは保存も反映もしない" do
      target, repository = usecase(Config::Root.default.to_json)
      target.load
      saved_before = repository.save_count

      invalid = Config::Root.default
      invalid.log_level = "verbose"

      target.save(invalid).should_not be_empty
      repository.save_count.should eq saved_before
      target.current.log_level.should eq "info"
    end
  end

  describe "#validate" do
    it "未知の language を弾く" do
      target, _ = usecase
      root = Config::Root.default
      root.language = "fr"

      target.validate(root).map(&.message).any?(&.includes?("language")).should be_true
    end

    it "auto と ja と en の language は通す" do
      target, _ = usecase
      root = Config::Root.default

      %w[auto ja en].each do |language|
        root.language = language
        target.validate(root).should be_empty
      end
    end

    it "未知の log_level を弾く" do
      target, _ = usecase
      root = Config::Root.default
      root.log_level = "verbose"

      target.validate(root).map(&.message).any?(&.includes?("log_level")).should be_true
    end

    it "未知の update.channel を弾く" do
      target, _ = usecase
      root = Config::Root.default
      root.update.channel = "nightly"

      target.validate(root).map(&.message).any?(&.includes?("update.channel")).should be_true
    end

    it "stable と test の update.channel は通す" do
      target, _ = usecase
      root = Config::Root.default

      %w[stable test].each do |channel|
        root.update.channel = channel
        target.validate(root).should be_empty
      end
    end
  end

  describe "#validate（高さの保護）" do
    it "既定値は通す" do
      target, _ = usecase
      target.validate(Config::Root.default).should be_empty
    end

    it "既定では書き込まない動かし方にする" do
      Config::Root.default.height.mode.should eq "observe"
    end

    it "off と observe と restore の height.mode は通す" do
      target, _ = usecase
      root = Config::Root.default

      %w[off observe restore].each do |mode|
        root.height.mode = mode
        target.validate(root).should be_empty
      end
    end

    it "未知の height.mode を弾く" do
      target, _ = usecase
      root = Config::Root.default
      root.height.mode = "auto"

      target.validate(root).map(&.message).any?(&.includes?("height.mode")).should be_true
    end

    it "範囲の外の数値を弾く" do
      target, _ = usecase

      {
        "height.settle_seconds"   => ->(root : Config::Root) { root.height.settle_seconds = 0.2 },
        "height.min_correction_m" => ->(root : Config::Root) { root.height.min_correction_m = 0.0 },
        "height.max_correction_m" => ->(root : Config::Root) { root.height.max_correction_m = 50.0 },
      }.each do |key, change|
        root = Config::Root.default
        change.call(root)
        target.validate(root).map(&.message).any?(&.includes?(key)).should be_true, "#{key} が通ってしまった"
      end
    end

    # 範囲はそれぞれ通っていても、下限が上限以上だと直す範囲が空になる。
    it "下限が上限以上の組み合わせを弾く" do
      target, _ = usecase
      root = Config::Root.default
      root.height.min_correction_m = 0.5
      root.height.max_correction_m = 0.5

      target.validate(root).should_not be_empty
    end

    it "古い設定ファイルに無い height は既定値で読む" do
      root = Config::Root.from_json(%({"log_level": "debug"}))

      root.height.mode.should eq "observe"
      root.height.settle_seconds.should eq 2.0
    end
  end

  describe "#validate（睡眠モード）" do
    it "OyasumiVR 連携は既定で使わない" do
      Config::Root.default.sleep.oyasumivr.enabled.should be_false
    end

    it "ダッシュボードのタブは既定で出す。古い設定ファイルに項目が無くても同じである" do
      Config::Root.default.dashboard.enabled.should be_true
      Config::Root.from_json("{}").dashboard.enabled.should be_true
      Config::Root.from_json(%({"dashboard": {"enabled": false}})).dashboard.enabled.should be_false
    end

    it "範囲の外の xsoverlay.port を弾く" do
      Config::Root.default.xsoverlay.enabled.should be_true
      target, _ = usecase
      root = Config::Root.default
      root.xsoverlay.port = 0
      target.validate(root).map(&.message).join.should contain("xsoverlay.port")
    end

    it "範囲の外の sleep.oyasumivr.poll_interval_s を弾く" do
      target, _ = usecase

      [0, 61].each do |seconds|
        root = Config::Root.default
        root.sleep.oyasumivr.poll_interval_s = seconds
        target.validate(root).map(&.message).any?(&.includes?("poll_interval_s")).should be_true
      end
    end
  end

  # アプリ自身が書き込む記録（SteamVR の登録）の書き戻し。
  # 利用者の操作を伴わずに走るため、外部の編集を巻き込まないことが要る。
  describe "#record" do
    it "記録を書き戻して動作へ反映する" do
      target, repository = usecase(Config::Root.default.to_json)
      target.load

      target.record(&.with_steamvr(true, "D:/tools/KxSleepKeeper.exe"))

      stored = Config::Root.from_json(repository.stored.not_nil!)
      stored.steamvr.auto_launch_registered.should be_true
      target.current.steamvr.last_exe_path.should eq "D:/tools/KxSleepKeeper.exe"
    end

    # 読み込んでから書き戻すまでの間に手で編集されると、
    # メモリ上のスナップショットで全体を置き換えて編集を失う。
    it "外部の編集を読み直してから記録を載せる" do
      target, repository = usecase(Config::Root.default.to_json)
      target.load

      edited = Config::Root.default
      edited.log_level = "debug"
      repository.edit_externally(edited.to_json)

      target.record(&.with_steamvr(true, "D:/tools/KxSleepKeeper.exe"))

      stored = Config::Root.from_json(repository.stored.not_nil!)
      # 記録は入っている。
      stored.steamvr.auto_launch_registered.should be_true
      # 外部の編集も残っている。
      stored.log_level.should eq "debug"
    end

    # 記録のついでに、利用者が編集の途中のものへ動作を切り替えるわけにはいかない。
    # 反映は「設定を再読み込み」を押したときに行う。
    it "読み直した内容は動作へ反映しない" do
      target, repository = usecase(Config::Root.default.to_json)
      target.load

      edited = Config::Root.default
      edited.log_level = "debug"
      repository.edit_externally(edited.to_json)

      target.record(&.with_steamvr(true, ""))

      target.current.log_level.should eq "info"
    end

    # 読み直せないものへ記録だけを載せることはできない。
    # 全体を上書きすれば書けるが、それでは外部の編集を失う。
    it "読み直せなければ書き戻しを見送る" do
      target, repository = usecase(Config::Root.default.to_json)
      target.load
      repository.edit_externally("{}")
      repository.unreadable = true
      before = repository.save_count

      target.record(&.with_steamvr(true, ""))

      repository.save_count.should eq before
    end

    # 直している途中のファイルを、記録を載せて不正なまま固定しない。
    it "読み直した設定が検証を通らなければ見送る" do
      target, repository = usecase(Config::Root.default.to_json)
      target.load

      broken = Config::Root.default
      broken.log_level = "verbose"
      repository.edit_externally(broken.to_json)
      before = repository.save_count

      target.record(&.with_steamvr(true, ""))

      repository.save_count.should eq before
    end

    # 反映しないまま同期済みとして扱うと、次の record が古い current を基準にする。
    # 一度守った手編集が、次の書き戻しで結局は消える。
    it "反映しなかった後の書き戻しでも手編集が残る" do
      target, repository = usecase(Config::Root.default.to_json)
      target.load

      edited = Config::Root.default
      edited.log_level = "debug"
      repository.edit_externally(edited.to_json)

      # 1 回目。読み直して記録を載せる（反映はしない）。
      target.record(&.with_steamvr(true, "D:/one.exe"))
      # 2 回目。SteamVR の再試行で続けて走る場合にあたる。
      target.record(&.with_steamvr(true, "D:/two.exe"))

      stored = Config::Root.from_json(repository.stored.not_nil!)
      stored.log_level.should eq "debug"
      stored.steamvr.last_exe_path.should eq "D:/two.exe"
    end

    # 読めていない設定へ書き戻すと、利用者の設定ごとファイルを失う。
    it "設定を読めていなければ書き戻さない" do
      target, repository = usecase(%({"log_level": "verbose"}))
      target.load
      target.readable?.should be_false
      before = repository.save_count

      target.record(&.with_steamvr(true, ""))

      repository.save_count.should eq before
    end

    # 読み直した設定そのものは反映しないが、記録を落とすと登録が決着しない。
    # steamvr_retry_needed? が成立し続け、60 秒ごとに登録し直すことになる。
    it "外部の編集を反映しない場合でも記録は current へ載せる" do
      target, repository = usecase(Config::Root.default.to_json)
      target.load

      edited = Config::Root.default
      edited.log_level = "debug"
      repository.edit_externally(edited.to_json)

      target.record(&.with_steamvr(true, "D:/tools/KxSleepKeeper.exe"))

      # 記録は反映されている。
      target.current.steamvr.auto_launch_configured.should be_true
      # 外部の編集は反映されていない。
      target.current.log_level.should eq "info"
    end

    # 読んでから書くまでの隙間に編集されると、その編集を書き潰す。
    # 隙間そのものは消せないが、record の中で起こす分は防ぐ。
    it "読んだ後に変更されていたら書き戻しを見送る" do
      target, repository = usecase(Config::Root.default.to_json)
      target.load
      # 更新時刻を読んだ後、書き出しの前に編集される状況を真似る。
      repository.edit_after_next_check = %({"log_level": "debug"})
      before = repository.save_count

      target.record(&.with_steamvr(true, ""))

      repository.save_count.should eq before
      Config::Root.from_json(repository.stored.not_nil!).log_level.should eq "debug"
    end

    it "書けたかどうかを返す" do
      target, _ = usecase(Config::Root.default.to_json)
      target.load

      target.record(&.with_steamvr(true, "")).should be_true
    end

    it "書けなかった場合は偽を返す" do
      target, _ = usecase(%({"log_level": "verbose"}))
      target.load

      target.record(&.with_steamvr(true, "")).should be_false
    end

    # 書き出さないことと反映しないことは別である。
    # 反映しないと自動起動の登録が決着せず、再試行の条件が成立し続ける。
    it "設定を読めていなくても記録は動作へ反映する" do
      target, _ = usecase(%({"log_level": "verbose"}))
      target.load
      target.readable?.should be_false

      target.record(&.with_steamvr(true, "D:/tools/KxSleepKeeper.exe"))

      target.current.steamvr.auto_launch_registered.should be_true
      target.current.steamvr.auto_launch_configured.should be_true
    end

    # 書き出せない状況でも、記録は動作へ反映して呼び出し側へ失敗を返す。
    # 例外で抜けると、反映も戻り値も落ちて、登録が決着しないまま再試行が止まらない。
    it "書き出せなかった場合は反映だけを行って偽を返す" do
      target, repository = usecase(Config::Root.default.to_json)
      target.load
      repository.unwritable = true

      target.record(&.with_steamvr(true, "D:/tools/KxSleepKeeper.exe")).should be_false

      target.current.steamvr.auto_launch_registered.should be_true
      target.current.steamvr.auto_launch_configured.should be_true
    end

    # 読み終えた直後に編集されると、current は読んだ内容のままで更新時刻だけが進む。
    # これを同期済みとして覚えると、次の記録が後から書かれたほうを読み直さずに潰す。
    it "読み込みの直後に編集されていたら、記録の前に読み直す" do
      target, repository = usecase(Config::Root.default.to_json)

      edited = Config::Root.default
      edited.log_level = "debug"
      repository.edit_after_next_load = edited.to_json
      target.load

      target.record(&.with_steamvr(true, "D:/tools/KxSleepKeeper.exe"))

      stored = Config::Root.from_json(repository.stored.not_nil!)
      stored.log_level.should eq "debug"
      stored.steamvr.auto_launch_registered.should be_true
    end

    # 起動時に読めなかったファイルを利用者が直しても、readable? だけを見ていると
    # 「設定を再読み込み」を押すまで記録が一度も残らない。
    it "読めなかった設定が直っていれば記録を書き戻す" do
      target, repository = usecase(%({"log_level": "verbose"}))
      target.load
      target.readable?.should be_false

      repository.edit_externally(Config::Root.default.to_json)
      before = repository.save_count

      target.record(&.with_steamvr(true, "D:/tools/KxSleepKeeper.exe")).should be_true

      repository.save_count.should eq before + 1
      Config::Root.from_json(repository.stored.not_nil!).steamvr.auto_launch_registered.should be_true
    end

    # record が触るのは on_apply が配らない項目だけである。
    # 呼ぶと、記録が書けない間の書き直しのたびに設定全体の再適用が走り、
    # 未確認のチャンネルがあれば 24 時間ごとのはずの更新の確認まで毎分走る。
    it "設定全体の再適用は行わない" do
      target, _ = usecase(Config::Root.default.to_json)
      target.load
      applied = 0
      target.on_apply = ->(_root : Config::Root) do
        applied += 1
        nil
      end

      target.record(&.with_steamvr(true, ""))

      applied.should eq 0
    end

    it "再読み込みの直後に編集されていたら、記録の前に読み直す" do
      target, repository = usecase(Config::Root.default.to_json)
      target.load

      edited = Config::Root.default
      edited.log_level = "debug"
      repository.edit_after_next_load = edited.to_json
      target.reload

      target.record(&.with_steamvr(true, "D:/tools/KxSleepKeeper.exe"))

      stored = Config::Root.from_json(repository.stored.not_nil!)
      stored.log_level.should eq "debug"
      stored.steamvr.auto_launch_registered.should be_true
    end
  end
end
