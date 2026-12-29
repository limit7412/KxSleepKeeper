require "file_utils"
require "log"

require "./models"
require "./repository"

module Driver
  # ファイルの一式を base の下へ書き出す。
  #
  # 中身が同じファイルは書かない。SteamVR が読み込んでいる DLL でも、同じ版なら導入をやり直せる。
  def self.write(files : Array(BundledFile), base : String) : Nil
    files.each do |file|
      path = File.join(base, file.path)
      next if File.file?(path) && File.size(path) == file.content.size && File.read(path).to_slice == file.content

      Dir.mkdir_p(File.dirname(path))
      File.write(path, file.content)
    end
  end

  # ドライバを導入し、更新し、取り外す。
  #
  # 書き出す先は版ごとに分ける（root/版/kxsleepkeeper）。SteamVR が読み込んでいる DLL は上書きできないので、
  # 新しい版は別のフォルダへ書き、登録だけを付け替える。古いフォルダは、読み込まれなくなった次の起動で消す。
  #
  # 同じ名前のドライバを 2 か所に登録しない。導入のときは、ほかの場所の登録（zip から手で入れたもの）を外す。
  # 外すのは登録だけで、こちらで書き出していないフォルダのファイルには触らない。
  class Usecase
    Log = ::Log.for("driver")

    # 版ごとのフォルダへ、ドライバと並べて置くライセンスのファイル。
    LICENSE_FILE = "OPENVR-LICENSE.txt"

    # SteamVR が、フォルダをドライバとして読むのに要るファイル。欠けていれば、登録があっても読み込まれない。
    REQUIRED_FILES = ["driver.vrdrivermanifest", "bin/win64/driver_#{NAME}.dll"]

    # delete は、フォルダを中身ごと消す手続きである。消せなければ File::Error か IO::Error を投げる。
    # 既定は FileUtils.rm_r である。FileUtils.rm_rf は失敗を黙って捨てるので、消せたかを確かめられない。
    def initialize(
      @bundle : Bundle,
      @registry : Registry,
      @root : String,
      @version : String,
      @delete : String -> Nil = ->(path : String) { FileUtils.rm_r(path) },
    )
      @restart_pending = false
    end

    # この本体の版を書き出すフォルダ。SteamVR へ登録するのはこのフォルダである。
    def target : String
      File.join(@root, @version, NAME)
    end

    def status : Status
      path = registered.first?
      Status.new(
        registration: registration(path),
        path: path,
        bundled: !@bundle.files.nil?,
        steamvr_found: @registry.available?,
        restart_pending: @restart_pending,
      )
    end

    # ドライバを書き出して登録する。
    #
    # loaded は、SteamVR がいま動いているか（ドライバを読み込み終えているか）である。
    # 動いていれば、反映は次の起動になる。
    def install(loaded : Bool) : Outcome
      files = @bundle.files
      return Outcome::NotBundled unless files
      return Outcome::SteamVRNotFound unless @registry.available?

      begin
        Driver.write(files, File.dirname(target))
      rescue exception : IO::Error | File::Error
        Log.error(exception: exception) { "ドライバを書き出せなかった: #{target}" }
        return Outcome::WriteFailed
      end

      # 先に古い登録を外す。足してから外すと、外せなかったときに同じ名前のドライバが 2 つ登録されたまま残る。
      others = registered.reject { |path| same?(path, target) }
      others.each do |path|
        next if @registry.remove(path)

        Log.error { "古いドライバの登録を外せなかった: #{path}" }
        return Outcome::RegisterFailed
      end

      unless registered?(target) || (@registry.add(target) && registered?(target))
        Log.error { "ドライバを登録できなかった: #{target}" }
        restore(others)
        return Outcome::RegisterFailed
      end

      @restart_pending = true if loaded
      Log.info { "ドライバを登録した: #{target}" }
      Outcome::Installed
    end

    # ドライバの登録を外し、こちらで書き出したファイルを消す。
    def remove(loaded : Bool) : Outcome
      paths = registered
      return Outcome::NotRegistered if paths.empty?
      return Outcome::SteamVRNotFound unless @registry.available?

      failed = paths.reject { |path| @registry.remove(path) }
      unless failed.empty? && registered.empty?
        Log.error { "ドライバの登録を外せなかった: #{(failed.empty? ? registered : failed).join(", ")}" }
        return Outcome::RegisterFailed
      end

      @restart_pending = true if loaded
      Log.info { "ドライバの登録を外した: #{paths.join(", ")}" }
      # 読み込まれている最中の DLL は消せない。残った分は、次の起動で片付ける。
      clean
      Outcome::Removed
    end

    # 起動のときに、登録を本体の版へ合わせる。行ったことがあれば結末を返す。
    #
    # 付け替えるのは、こちらで書き出したフォルダを登録してある場合だけである。
    # 登録が無ければ何もしない。入れるかどうかは利用者が決める。
    # 手で登録したものも付け替えない。開発中のビルドを登録していることがあり、勝手に差し替えると確かめたい対象が替わる。
    def refresh(loaded : Bool) : Outcome?
      return nil unless registration(registered.first?).stale?
      return nil if @bundle.files.nil? || !@registry.available?

      Log.info { "登録してあるドライバが本体の版と違うため、#{@version} へ付け替える" }
      install(loaded)
    end

    # 登録していない版のフォルダを消す。消せなくても投げない。
    #
    # 消すのは root の直下にある版のフォルダだけである。登録中のフォルダは残す。
    # SteamVR が読み込んでいる最中の DLL は消せない。そのフォルダは残り、次の起動でまた試す。
    # 付け替えた直後は、動いている SteamVR が前の版の DLL を読み込んだままなので、必ずこの場合になる。
    def clean : Nil
      return unless Dir.exists?(@root)
      # 登録を読めない間は消さない。読めないだけで、登録中のフォルダかもしれない。
      return unless @registry.available?

      keep = registered.map { |path| normalize(File.dirname(path)) }
      Dir.children(@root).each do |name|
        directory = File.join(@root, name)
        next unless File.directory?(directory)
        next if keep.includes?(normalize(directory))

        begin
          @delete.call(directory)
        rescue exception : IO::Error | File::Error
          Log.info { "使っていないドライバのフォルダを消せなかった（次の起動でまた試す）: #{directory}（#{exception.message}）" }
          next
        end
        # 投げずに戻っても、残っていれば消せていない。
        if Dir.exists?(directory)
          Log.info { "使っていないドライバのフォルダを消せなかった（次の起動でまた試す）: #{directory}" }
        else
          Log.info { "使っていないドライバのフォルダを消した: #{directory}" }
        end
      end
    rescue exception : IO::Error | File::Error
      Log.warn(exception: exception) { "ドライバのフォルダを片付けられなかった: #{@root}" }
    end

    # 外した登録を戻す。
    #
    # 新しい版を登録できなかったときに呼ぶ。戻さないと、ドライバがどこにも登録されていない状態が残る。
    # 起動のときの付け替えは登録が無ければ何もしないので、利用者が導入し直すまで足の向きの固定が使えなくなる。
    private def restore(paths : Array(String)) : Nil
      paths.each do |path|
        next if registered?(path)

        if @registry.add(path)
          Log.info { "前の登録へ戻した: #{path}" }
        else
          Log.error { "前の登録へ戻せなかった: #{path}" }
        end
      end
    end

    # 登録してあるフォルダのうち、このアプリのドライバのもの。
    private def registered : Array(String)
      @registry.drivers.select { |path| File.basename(normalize(path)) == NAME }
    end

    private def registered?(path : String) : Bool
      registered.any? { |candidate| same?(candidate, path) }
    end

    private def registration(path : String?) : Registration
      return Registration::None unless path
      return Registration::External unless managed?(path)

      same?(path, target) && intact?(path) ? Registration::Current : Registration::Stale
    end

    # こちらで書き出したフォルダか。
    private def managed?(path : String) : Bool
      normalize(path).starts_with?("#{normalize(@root)}/")
    end

    private def intact?(path : String) : Bool
      REQUIRED_FILES.all? { |name| File.file?(File.join(path, name)) }
    end

    private def same?(left : String, right : String) : Bool
      normalize(left) == normalize(right)
    end

    # パスを見比べる形へ直す。Windows のパスは大文字と小文字を区別せず、区切りも 2 通りある。
    private def normalize(path : String) : String
      path.gsub('\\', '/').rstrip('/').downcase
    end
  end
end
