require "../spec_helper"
require "../../src/height/usecase"

# 時刻を手で進めながら usecase を回す。
private class Driver
  getter usecase : Height::Usecase
  getter repository : Fakes::HeightRepository
  getter now : Time::Instant

  STEP = 100.milliseconds

  def initialize(mode = Height::Mode::Restore, settle = 5.seconds, min = 0.05, max = 3.0)
    @repository = Fakes::HeightRepository.new
    @usecase = Height::Usecase.new(@repository, Height::Settings.new(mode, settle, min, max))
    @now = Time.instant
  end

  def run(span : Time::Span) : Nil
    (span / STEP).round.to_i.times do
      @now += STEP
      @usecase.step(@now)
    end
  end

  # 起動の直後の待ちを過ぎ、ロスト前の基準位置を決められるだけ溜める。
  def warm_up : Nil
    run(Height::Usecase::STARTUP_GRACE + 5.seconds)
  end

  # span の間トラッキングを失い、その間にプレイスペースが shift だけ下がる。
  # 原点が下がると、HMD はそのぶん高く見える。
  def lose_for(span : Time::Span, shift : Float64 = 0.0) : Nil
    @repository.lose
    run(span)
    @repository.floor -= shift
    @repository.regain
  end

  def outcomes : Array(Height::Outcome)
    @usecase.history.map(&.outcome)
  end

  # HMD の見えている高さ。
  def seen_height : Float64
    @repository.hmd_sample.not_nil!.position.y
  end
end

describe Height::Usecase do
  describe "#step" do
    it "記録を足すたびに、フックへ知らせる" do
      driver = Driver.new
      seen = [] of Height::Outcome
      driver.usecase.on_record = ->(record : Height::Record) { seen << record.outcome; nil }
      driver.warm_up

      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(8.seconds)

      seen.should eq [Height::Outcome::Corrected]
    end

    it "復帰後に高さがずれていれば、ロスト前の高さへ戻す" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(10.seconds, shift: 0.42)
      driver.seen_height.should be_close(1.42, 1e-6)
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.seen_height.should be_close(1.0, 1e-4)
      record = driver.usecase.history.last
      record.height_delta.should be_close(0.42, 1e-4)
      record.lost_for.should be_close(10.seconds, 200.milliseconds)
      driver.usecase.phase.should eq Height::Usecase::Phase::Tracking
    end

    it "低く見える向きにずれた場合も戻す" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(10.seconds, shift: -0.6)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.seen_height.should be_close(1.0, 1e-4)
    end

    it "観察だけの設定では、戻す量を記録して何も書かない" do
      driver = Driver.new(mode: Height::Mode::Observe)
      driver.warm_up

      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Observed]
      driver.usecase.history.last.height_delta.should be_close(0.42, 1e-4)
      driver.repository.writes.should be_empty
    end

    it "動かさない設定では、ロストも記録しない" do
      driver = Driver.new(mode: Height::Mode::Off)
      driver.warm_up

      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(8.seconds)

      driver.usecase.history.should be_empty
      driver.repository.writes.should be_empty
      driver.usecase.phase.should eq Height::Usecase::Phase::Idle
    end

    it "睡眠モードでなければ、戻す量を記録して何も書かない" do
      driver = Driver.new
      driver.usecase.sleeping = -> { false }
      driver.warm_up

      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::NotSleeping]
      driver.repository.writes.should be_empty
    end

    # ロストの間に起きた場合、その後の基準位置の変化は利用者の操作でありうる。
    it "ロストの間に睡眠モードが切れたら書かない" do
      driver = Driver.new
      asleep = true
      driver.usecase.sleeping = -> { asleep }
      driver.warm_up

      driver.repository.lose
      driver.run(10.seconds)
      asleep = false
      driver.repository.floor -= 0.42
      driver.repository.regain
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::NotSleeping]
      driver.repository.writes.should be_empty
    end

    it "睡眠モードでなくても手動の操作は受け付ける" do
      driver = Driver.new
      driver.usecase.sleeping = -> { false }
      driver.warm_up
      driver.usecase.remember
      driver.repository.floor -= 0.42

      driver.usecase.restore.outcome.should eq Height::ManualOutcome::Restored
    end

    it "高さが変わっていなければ書かない" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(10.seconds)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Unchanged]
      driver.repository.writes.should be_empty
    end

    it "下限より小さいずれは書かない" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(10.seconds, shift: 0.03)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Unchanged]
      driver.repository.writes.should be_empty
    end

    it "上限より大きいずれは書かない" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(10.seconds, shift: 4.0)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::OutOfRange]
      driver.repository.writes.should be_empty
    end

    it "復帰してから設定の時間が過ぎるまでは判定しない" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(4.seconds)
      driver.usecase.history.should be_empty
      driver.usecase.phase.should eq Height::Usecase::Phase::Settling

      driver.run(3.seconds)
      driver.outcomes.should eq [Height::Outcome::Corrected]
    end

    # 待っている間の高さを元の高さとして覚えると、ずれたままの高さへ「戻す」ことになる。
    it "落ち着く前にまた失っても、最初のロスト前の高さへ戻す" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(1.second)
      driver.lose_for(3.seconds)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.seen_height.should be_close(1.0, 1e-4)
    end

    it "書き直した高さを次のロストの元の高さに混ぜない" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(12.seconds)
      driver.lose_for(10.seconds, shift: 0.3)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected, Height::Outcome::Corrected]
      driver.usecase.history.last.height_delta.should be_close(0.3, 1e-4)
      driver.seen_height.should be_close(1.0, 1e-4)
    end

    it "書き直しても戻らなければ、回数の上限で打ち切る" do
      driver = Driver.new
      driver.warm_up
      driver.repository.ignore_write = true

      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(30.seconds)

      driver.outcomes.should eq [Height::Outcome::GaveUp]
      driver.repository.writes.size.should eq Height::Usecase::MAX_ATTEMPTS
      driver.usecase.phase.should eq Height::Usecase::Phase::Tracking
    end

    # 確定できたと返っても、基準位置が変わらないことがある。
    it "書いても基準位置が変わらなければ、設定の時間を待たずに確かめて書き直す" do
      driver = Driver.new
      driver.warm_up
      driver.repository.drop_writes = 1

      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(5.seconds + Height::Usecase::VERIFY_AFTER + 200.milliseconds)

      driver.repository.writes.size.should eq 2
      driver.seen_height.should be_close(1.0, 1e-4)
    end

    it "書き直しが 2 回になっても、記録は 1 件にする" do
      driver = Driver.new
      driver.warm_up
      driver.repository.drop_writes = 1

      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(20.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.usecase.history.last.height_delta.should be_close(0.42, 1e-4)
      driver.repository.writes.size.should eq 2
    end

    it "書いた後、戻ったことを確かめるまでは記録しない" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(5.seconds + 300.milliseconds)

      driver.repository.writes.size.should eq 1
      driver.usecase.history.should be_empty
      driver.usecase.phase.should eq Height::Usecase::Phase::Settling
    end

    it "2 回目から後の書き直しは、設定の時間を空ける" do
      driver = Driver.new
      driver.warm_up
      driver.repository.ignore_write = true

      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(5.seconds + Height::Usecase::VERIFY_AFTER + 4.seconds)

      driver.repository.writes.size.should eq 2
    end

    it "復帰後に基準位置を読めなければ書かない" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(10.seconds, shift: 0.42)
      driver.repository.unreadable = true
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::NoBaseline]
      driver.repository.writes.should be_empty
    end

    # 異常な値と比べると、差を高さのずれとして書き直すことになる。
    it "復帰後に読んだ基準位置が異常な値なら書かない" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(10.seconds, shift: 0.42)
      driver.repository.zero_pose_override = Height::ZeroPose.new(StaticArray(Float32, 12).new(0_f32))
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::NoBaseline]
      driver.repository.writes.should be_empty
    end

    # トラッキングの乱れでは、基準位置は動かないまま HMD の位置だけが飛ぶ。
    # それを基準位置で打ち消すと、乱れが収まった後にずれが残る。
    it "基準位置が変わらず HMD の位置だけが変わった場合は書かない" do
      driver = Driver.new
      driver.warm_up

      driver.repository.lose
      driver.run(3.seconds)
      driver.repository.head = Height::Position.new(0.0, 2.0, 0.0)
      driver.repository.regain
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Unchanged]
      driver.usecase.history.last.height_delta.should be_close(0.0, 1e-6)
      driver.repository.writes.should be_empty
    end

    it "ロストが無ければ、HMD の位置が飛んでも何もしない" do
      driver = Driver.new
      driver.warm_up

      driver.repository.head = Height::Position.new(0.0, 2.0, 0.0)
      driver.run(2.seconds)
      driver.repository.head = Height::Position.new(0.0, 1.0, 0.0)
      driver.run(8.seconds)

      driver.usecase.history.should be_empty
      driver.repository.writes.should be_empty
    end

    # ほかのアプリでプレイスペースを動かす操作にあたる。
    it "トラッキングできている間に変わった基準位置は、新しい元の高さとして受け入れる" do
      driver = Driver.new
      driver.warm_up

      driver.repository.floor -= 0.42
      driver.run(5.seconds)
      driver.usecase.history.should be_empty

      driver.lose_for(10.seconds)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Unchanged]
      driver.repository.writes.should be_empty
    end

    it "基準位置が動いている間は判定を待つ" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(4500.milliseconds)
      # 判定の直前から、基準位置が少しずつ動き続ける。
      15.times do
        driver.repository.floor -= 0.01
        driver.run(100.milliseconds)
      end
      driver.usecase.history.should be_empty

      driver.run(2.seconds)
      driver.outcomes.should eq [Height::Outcome::Moved]
      driver.usecase.history.last.height_delta.should be_close(0.57, 1e-4)
    end

    # 復帰の 4 秒後に、利用者がプレイスペースを掴んで下げた記録にあたる。
    it "復帰後の待ちの間に滑らかに動いた高さは、利用者の操作と見て戻さない" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(4.seconds)
      driver.run(4.seconds)
      4.times do
        driver.repository.floor += 0.05
        driver.run(100.milliseconds)
      end
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Moved]
      driver.usecase.history.last.height_delta.should be_close(-0.20, 1e-4)
      driver.repository.writes.should be_empty
      driver.usecase.phase.should eq Height::Usecase::Phase::Tracking
    end

    it "観察だけの設定でも、滑らかに動いた高さはずれと記録しない" do
      driver = Driver.new(mode: Height::Mode::Observe)
      driver.warm_up

      driver.lose_for(4.seconds)
      driver.run(1.second)
      3.times do
        driver.repository.floor += 0.05
        driver.run(100.milliseconds)
      end
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Moved]
    end

    it "ゆっくり動かした高さも、利用者の操作と見る" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(4.seconds)
      driver.run(500.milliseconds)
      # 1 秒に 2 cm の速さで 4 秒かける。
      40.times do
        driver.repository.floor -= 0.002
        driver.run(100.milliseconds)
      end
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Moved]
      driver.repository.writes.should be_empty
    end

    # SteamVR の読み直しが、復帰の少し後に起きる場合にあたる。
    it "復帰後の待ちの間に 1 拍で替わった高さは戻す" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(4.seconds)
      driver.run(2.seconds)
      driver.repository.floor -= 0.42
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.seen_height.should be_close(1.0, 1e-4)
    end

    # 読めなかった拍の間に何拍かけて動いたのかは分からない。
    it "基準位置を読めなかった拍を挟んだ 2 回の変化は、滑らかな動きに数えない" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(4.seconds)
      driver.run(1.second)
      driver.repository.floor -= 0.2
      driver.run(100.milliseconds)
      driver.repository.unreadable = true
      driver.run(300.milliseconds)
      driver.repository.unreadable = false
      driver.repository.floor -= 0.2
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.usecase.history.last.height_delta.should be_close(0.4, 1e-4)
    end

    it "滑らかに動いても、差が下限に届かなければ変わっていないと記録する" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(4.seconds)
      driver.run(1.second)
      3.times do
        driver.repository.floor -= 0.01
        driver.run(100.milliseconds)
      end
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Unchanged]
    end

    it "動かしている最中に失った場合も、利用者の操作と見て戻さない" do
      driver = Driver.new
      driver.warm_up

      5.times do
        driver.repository.floor -= 0.05
        driver.run(100.milliseconds)
      end
      driver.lose_for(4.seconds, shift: 0.1)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Moved]
      driver.repository.writes.should be_empty
    end

    it "待ちの間に失い直しても、その前の滑らかな動きを覚えている" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(4.seconds)
      driver.run(1.second)
      4.times do
        driver.repository.floor += 0.05
        driver.run(100.milliseconds)
      end
      driver.lose_for(3.seconds)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Moved]
      driver.repository.writes.should be_empty
    end

    it "利用者の操作と見た次のロストでは、あらためて判定する" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(4.seconds)
      driver.run(1.second)
      4.times do
        driver.repository.floor += 0.05
        driver.run(100.milliseconds)
      end
      driver.run(8.seconds)
      driver.lose_for(4.seconds, shift: 0.3)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Moved, Height::Outcome::Corrected]
      driver.usecase.history.last.height_delta.should be_close(0.3, 1e-4)
    end

    it "1 秒に満たないロストは判定せず、回数にも数えない" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(500.milliseconds, shift: 0.42)
      driver.usecase.phase.should eq Height::Usecase::Phase::Lost
      driver.run(8.seconds)

      driver.usecase.history.should be_empty
      driver.repository.writes.should be_empty
      driver.usecase.lost_count.should eq 0
      driver.usecase.phase.should eq Height::Usecase::Phase::Tracking
    end

    it "1 秒以上のロストは回数に数える" do
      driver = Driver.new
      driver.warm_up

      driver.repository.lose
      driver.run(900.milliseconds)
      driver.usecase.lost_count.should eq 0
      driver.run(300.milliseconds)
      driver.usecase.lost_count.should eq 1
      driver.repository.regain
      driver.run(8.seconds)

      driver.usecase.lost_count.should eq 1
      driver.outcomes.should eq [Height::Outcome::Unchanged]
    end

    it "失っていた拍がちょうど 1 秒に達して戻ったロストも、回数に数える" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(1.second)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Unchanged]
      driver.usecase.lost_count.should eq 1
    end

    # ロストの直前に変わった基準位置と同じく、続くロストによる変化として扱う。
    it "短いロストの間に変わった高さは、1 秒以内に長いロストが続けば戻す" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(300.milliseconds, shift: 0.42)
      driver.run(300.milliseconds)
      driver.lose_for(4.seconds)
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.seen_height.should be_close(1.0, 1e-4)
    end

    it "短いロストの間に変わった高さは、長いロストが続かなければ受け入れる" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(300.milliseconds, shift: 0.42)
      driver.run(3.seconds)
      driver.lose_for(4.seconds)
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Unchanged]
      driver.repository.writes.should be_empty
    end

    # 短いロストで窓を捨てると、続くロストで元の高さを決められない。
    it "短いロストの直後に長く失っても、短いロストの前の高さへ戻す" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(300.milliseconds)
      driver.run(300.milliseconds)
      driver.lose_for(4.seconds, shift: 0.42)
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.seen_height.should be_close(1.0, 1e-4)
    end

    it "待ちの間の短いロストでは、判定を打ち切らない" do
      driver = Driver.new
      driver.warm_up

      driver.lose_for(4.seconds, shift: 0.42)
      driver.run(1.second)
      driver.lose_for(300.milliseconds)
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.usecase.lost_count.should eq 1
    end

    it "確定に失敗したら、書き直したとは記録しない" do
      driver = Driver.new
      driver.warm_up
      driver.repository.fail_write = true

      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::WriteFailed]
    end

    # 起動の直後は、初期化で基準位置と HMD の位置が飛ぶ。
    it "つないだ直後のロストは扱わない" do
      driver = Driver.new
      driver.run(5.seconds)

      driver.lose_for(5.seconds, shift: 0.42)
      driver.run(8.seconds)

      driver.usecase.history.should be_empty
      driver.repository.writes.should be_empty
    end

    it "ロストの前に基準位置を読めていなければ書かない" do
      driver = Driver.new
      driver.repository.unreadable = true
      driver.warm_up

      driver.repository.lose
      driver.run(10.seconds)
      driver.repository.unreadable = false
      driver.repository.floor -= 0.42
      driver.repository.regain
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::NoBaseline]
      driver.repository.writes.should be_empty
    end

    it "SteamVR へつなぎ直したら、前の起動で測った高さを使わない" do
      driver = Driver.new
      driver.warm_up

      driver.repository.session = 2_i64
      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(8.seconds)

      driver.usecase.history.should be_empty
      driver.repository.writes.should be_empty
    end

    it "姿勢が有効なままトラッキング結果だけが変わるロストも検知する" do
      driver = Driver.new
      driver.warm_up

      driver.repository.pose_valid.should be_true
      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
    end

    it "姿勢が無効になるロストも検知する" do
      driver = Driver.new
      driver.warm_up

      driver.repository.pose_valid = false
      driver.run(10.seconds)
      driver.repository.floor -= 0.42
      driver.repository.pose_valid = true
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
    end

    # 基準位置の読み直しが、ロストを検知する少し前に起きる場合にあたる。
    it "トラッキングを失う直前に変わった基準位置を、元の高さに使わない" do
      driver = Driver.new
      driver.warm_up

      driver.repository.floor -= 0.42
      driver.run(500.milliseconds)
      driver.lose_for(10.seconds)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.usecase.history.last.height_delta.should be_close(0.42, 1e-4)
      driver.seen_height.should be_close(1.0, 1e-4)
    end

    it "履歴は上限の件数までしか持たない" do
      driver = Driver.new(mode: Height::Mode::Observe)
      driver.warm_up

      (Height::Usecase::HISTORY_LIMIT + 3).times do
        driver.lose_for(2.seconds)
        driver.run(6.seconds)
      end

      driver.usecase.history.size.should eq Height::Usecase::HISTORY_LIMIT
    end
  end

  describe "水平の位置の復元" do
    it "高さと一緒に水平の位置がずれていれば、両方をロスト前へ戻す" do
      driver = Driver.new
      driver.warm_up

      driver.repository.lose
      driver.run(3.seconds)
      driver.repository.floor -= 1.5
      driver.repository.side += 0.37
      driver.repository.regain
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.repository.floor.should be_close(0.0, 1e-4)
      driver.repository.side.should be_close(0.0, 1e-4)
      record = driver.usecase.history.last
      record.height_delta.should be_close(1.5, 1e-4)
      record.horizontal_delta.should be_close(0.37, 1e-4)
    end

    it "水平の位置だけがずれた場合も戻す" do
      driver = Driver.new
      driver.warm_up

      driver.repository.lose
      driver.run(3.seconds)
      driver.repository.side += 0.37
      driver.repository.regain
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.repository.side.should be_close(0.0, 1e-4)
      driver.repository.floor.should be_close(0.0, 1e-4)
    end

    it "水平のずれが下限より小さければ書かない" do
      driver = Driver.new
      driver.warm_up

      driver.repository.lose
      driver.run(3.seconds)
      driver.repository.side += 0.03
      driver.repository.regain
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Unchanged]
      driver.repository.writes.should be_empty
    end

    it "水平のずれが上限より大きければ書かない" do
      driver = Driver.new
      driver.warm_up

      driver.repository.lose
      driver.run(3.seconds)
      driver.repository.floor -= 0.3
      driver.repository.side += 3.5
      driver.repository.regain
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::OutOfRange]
      driver.repository.writes.should be_empty
    end

    it "観察だけの設定では、水平のずれを記録して何も書かない" do
      driver = Driver.new(mode: Height::Mode::Observe)
      driver.warm_up

      driver.repository.lose
      driver.run(3.seconds)
      driver.repository.side += 0.37
      driver.repository.regain
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Observed]
      driver.usecase.history.last.horizontal_delta.should be_close(0.37, 1e-4)
      driver.repository.writes.should be_empty
    end

    # 記憶するのは高さである。記憶した後で横へ動かした操作は、そのまま受け入れる。
    it "記憶があっても、水平の位置は記憶したときではなくロスト前へ戻す" do
      driver = Driver.new
      driver.warm_up
      driver.usecase.remember

      driver.repository.floor -= 0.1
      driver.repository.side += 0.5
      driver.run(5.seconds)
      driver.repository.lose
      driver.run(3.seconds)
      driver.repository.floor -= 0.3
      driver.repository.side += 0.37
      driver.repository.regain
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.repository.floor.should be_close(0.0, 1e-4)
      driver.repository.side.should be_close(0.5, 1e-4)
    end

    it "ロストの間に水平の位置だけが変わり、高さが記憶と違っていれば、高さも記憶へ合わせる" do
      driver = Driver.new
      driver.warm_up
      driver.usecase.remember

      driver.repository.floor -= 0.1
      driver.run(5.seconds)
      driver.repository.lose
      driver.run(3.seconds)
      driver.repository.side += 0.37
      driver.repository.regain
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.repository.floor.should be_close(0.0, 1e-4)
      driver.repository.side.should be_close(0.0, 1e-4)
    end
  end

  describe "#settings=" do
    it "設定が変わったら測りかけの状態を捨てる" do
      driver = Driver.new
      driver.warm_up
      driver.repository.lose
      driver.run(1.second)
      driver.usecase.phase.should eq Height::Usecase::Phase::Lost

      driver.usecase.settings = Height::Settings.new(Height::Mode::Observe)

      driver.usecase.phase.should eq Height::Usecase::Phase::Idle
    end

    it "同じ設定を入れ直しても状態を保つ" do
      driver = Driver.new
      driver.warm_up

      driver.usecase.settings = driver.usecase.settings

      driver.usecase.phase.should eq Height::Usecase::Phase::Tracking
    end
  end

  describe "#remember と #restore" do
    it "覚えた高さへ戻す" do
      driver = Driver.new(mode: Height::Mode::Observe)
      driver.warm_up

      remembered = driver.usecase.remember
      remembered.outcome.should eq Height::ManualOutcome::Remembered
      remembered.value.should be_close(1.0, 1e-6)

      driver.repository.floor -= 0.42
      restored = driver.usecase.restore

      restored.outcome.should eq Height::ManualOutcome::Restored
      restored.value.should be_close(0.42, 1e-4)
      driver.seen_height.should be_close(1.0, 1e-4)
    end

    it "復帰後の待ちの間に手動で戻したら、自動の判定で書き直さない" do
      driver = Driver.new
      driver.warm_up
      driver.usecase.remember

      # 覚えた高さ 1.0 m より低い 0.8 m で寝ている間にロストし、復帰後は 1.2 m に見える。
      driver.repository.floor += 0.2
      driver.run(5.seconds)
      driver.lose_for(10.seconds, shift: 0.4)
      driver.run(500.milliseconds)
      driver.usecase.phase.settling?.should be_true

      driver.usecase.restore.outcome.should eq Height::ManualOutcome::Restored
      driver.usecase.phase.tracking?.should be_true
      driver.run(5.seconds)

      driver.seen_height.should be_close(1.0, 1e-4)
      driver.outcomes.should be_empty
    end

    it "動かさない設定でも手動の操作は受け付ける" do
      driver = Driver.new(mode: Height::Mode::Off)
      driver.warm_up

      driver.usecase.remember
      driver.repository.floor -= 0.42

      driver.usecase.restore.outcome.should eq Height::ManualOutcome::Restored
    end

    it "覚えていなければ、直近のロストの前にあった高さへ戻す" do
      driver = Driver.new(mode: Height::Mode::Observe)
      driver.warm_up
      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(8.seconds)

      driver.usecase.restore.outcome.should eq Height::ManualOutcome::Restored
      driver.seen_height.should be_close(1.0, 1e-4)
    end

    it "戻す先が無ければ書かない" do
      driver = Driver.new
      driver.warm_up

      driver.usecase.restore.outcome.should eq Height::ManualOutcome::NothingRemembered
      driver.repository.writes.should be_empty
    end

    it "高さが変わっていなければ書かない" do
      driver = Driver.new
      driver.warm_up
      driver.usecase.remember

      driver.usecase.restore.outcome.should eq Height::ManualOutcome::AlreadyThere
      driver.repository.writes.should be_empty
    end

    it "上限を超える差は戻さない" do
      driver = Driver.new
      driver.warm_up
      driver.usecase.remember
      driver.repository.floor -= 4.0

      driver.usecase.restore.outcome.should eq Height::ManualOutcome::OutOfRange
      driver.repository.writes.should be_empty
    end

    it "トラッキングを失っている間は覚えも戻しもしない" do
      driver = Driver.new
      driver.warm_up
      driver.usecase.remember
      driver.repository.lose

      driver.usecase.remember.outcome.should eq Height::ManualOutcome::NotTracked
      driver.usecase.restore.outcome.should eq Height::ManualOutcome::NotTracked
    end

    it "SteamVR につながっていなければ覚えない" do
      driver = Driver.new
      driver.repository.available = false

      driver.usecase.remember.outcome.should eq Height::ManualOutcome::NotTracked
    end

    it "書けなかったら戻したとは返さない" do
      driver = Driver.new
      driver.warm_up
      driver.usecase.remember
      driver.repository.floor -= 0.42
      driver.repository.fail_write = true

      driver.usecase.restore.outcome.should eq Height::ManualOutcome::WriteFailed
    end

    # 戻す前の基準位置が窓に残ると、次のロスト前の高さに古い高さが混ざる。
    it "手動で戻した直後のロストでも、戻した後の高さを元にする" do
      driver = Driver.new
      driver.warm_up
      driver.usecase.remember
      driver.repository.floor -= 0.42
      driver.run(3.seconds)
      driver.usecase.restore
      driver.run(3.seconds)

      driver.lose_for(10.seconds, shift: 0.2)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.usecase.history.last.height_delta.should be_close(0.2, 1e-4)
    end
  end

  describe "記憶した高さへの自動の復元" do
    # 記憶した後で手で下げた高さは、ロスト前の高さには入るが、戻す先にはしない。
    it "記憶があれば、ロスト前の高さではなく記憶したときの高さへ戻す" do
      driver = Driver.new
      driver.warm_up
      driver.usecase.remember

      driver.repository.floor -= 0.1
      driver.run(5.seconds)
      driver.lose_for(10.seconds, shift: 0.3)
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.usecase.history.last.height_delta.should be_close(0.4, 1e-4)
      driver.repository.floor.should be_close(0.0, 1e-4)
      driver.usecase.phase.should eq Height::Usecase::Phase::Tracking
    end

    # 寝ている間の頭の高さは、記憶したときと同じとは限らない。合わせるのは床の高さである。
    it "記憶したときと頭の高さが違っていても、基準位置の高さを合わせる" do
      driver = Driver.new
      driver.warm_up
      driver.usecase.remember

      driver.repository.head = Height::Position.new(0.0, 0.3, 0.0)
      driver.run(5.seconds)
      driver.lose_for(10.seconds, shift: 0.42)
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.repository.floor.should be_close(0.0, 1e-4)
      driver.seen_height.should be_close(0.3, 1e-4)
    end

    it "記憶した高さと違っていても、ロストの間に変わっていなければ書かない" do
      driver = Driver.new
      driver.warm_up
      driver.usecase.remember

      driver.repository.floor -= 0.42
      driver.run(5.seconds)
      driver.lose_for(10.seconds)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Unchanged]
      driver.repository.writes.should be_empty
    end

    it "ロストの間に変わった先が記憶した高さなら書かない" do
      driver = Driver.new
      driver.warm_up
      driver.usecase.remember

      driver.repository.floor -= 0.42
      driver.run(5.seconds)
      driver.lose_for(10.seconds, shift: -0.42)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Unchanged]
      driver.repository.writes.should be_empty
    end

    it "観察だけの設定では、記憶した高さとの差を記録する" do
      driver = Driver.new(mode: Height::Mode::Observe)
      driver.warm_up
      driver.usecase.remember

      driver.repository.floor -= 0.1
      driver.run(5.seconds)
      driver.lose_for(10.seconds, shift: 0.3)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::Observed]
      driver.usecase.history.last.height_delta.should be_close(0.4, 1e-4)
      driver.repository.writes.should be_empty
    end

    it "記憶した高さとの差が上限を超えていれば書かない" do
      driver = Driver.new(max: 0.5)
      driver.warm_up
      driver.usecase.remember

      driver.repository.floor -= 0.3
      driver.run(5.seconds)
      driver.lose_for(10.seconds, shift: 0.3)
      driver.run(8.seconds)

      driver.outcomes.should eq [Height::Outcome::OutOfRange]
      driver.repository.writes.should be_empty
    end

    it "記憶したときに基準位置を読めなければ、ロスト前の高さへ戻す" do
      driver = Driver.new
      driver.warm_up
      driver.repository.unreadable = true
      driver.usecase.remember.outcome.should eq Height::ManualOutcome::Remembered
      driver.repository.unreadable = false
      driver.usecase.remembered_zero.should be_nil

      driver.repository.floor -= 0.1
      driver.run(5.seconds)
      driver.lose_for(10.seconds, shift: 0.3)
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.repository.floor.should be_close(-0.1, 1e-4)
    end
  end

  describe "記憶した後の SteamVR へのつなぎ直し" do
    # つなぎ直すと、生のトラッキング空間が変わっていることがある。前の空間で覚えた基準位置は戻し先にしない。
    it "記憶した後でつなぎ直したら、記憶した基準位置ではなくロスト前の高さへ戻す" do
      driver = Driver.new
      driver.warm_up
      driver.usecase.remember

      driver.repository.session = 2_i64
      driver.repository.floor = -0.2
      driver.warm_up
      driver.lose_for(10.seconds, shift: 0.3)
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.usecase.history.last.height_delta.should be_close(0.3, 1e-4)
      driver.repository.floor.should be_close(-0.2, 1e-4)
      driver.usecase.remembered_height.should_not be_nil
    end

    it "つなぎ直した後で記憶し直せば、その高さへ戻す" do
      driver = Driver.new
      driver.warm_up
      driver.repository.session = 2_i64
      driver.warm_up
      driver.usecase.remember

      driver.repository.floor -= 0.1
      driver.run(5.seconds)
      driver.lose_for(10.seconds, shift: 0.3)
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.repository.floor.should be_close(0.0, 1e-4)
    end
  end

  describe "#forget" do
    it "記憶を消したら、自動の復元はロスト前の高さへ戻す" do
      driver = Driver.new
      driver.warm_up
      driver.usecase.remember
      driver.usecase.forget.outcome.should eq Height::ManualOutcome::Forgotten
      driver.usecase.remembered_height.should be_nil
      driver.usecase.remembered_zero.should be_nil

      driver.repository.floor -= 0.1
      driver.run(5.seconds)
      driver.lose_for(10.seconds, shift: 0.3)
      driver.run(12.seconds)

      driver.outcomes.should eq [Height::Outcome::Corrected]
      driver.repository.floor.should be_close(-0.1, 1e-4)
    end

    it "記憶を消したら、手動の復元は記憶した高さを使わない" do
      driver = Driver.new(mode: Height::Mode::Observe)
      driver.warm_up
      driver.usecase.remember
      driver.usecase.forget

      driver.usecase.restore.outcome.should eq Height::ManualOutcome::NothingRemembered
    end

    it "記憶が無ければ、消すものが無いと返す" do
      driver = Driver.new
      driver.usecase.forget.outcome.should eq Height::ManualOutcome::NothingToForget
    end

    it "SteamVR につながっていなくても消せる" do
      driver = Driver.new
      driver.warm_up
      driver.usecase.remember
      driver.repository.available = false

      driver.usecase.forget.outcome.should eq Height::ManualOutcome::Forgotten
    end
  end
end
