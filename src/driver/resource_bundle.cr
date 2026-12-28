require "./repository"

module Driver
  {% if flag?(:windows) %}
    @[::Link("kernel32")]
    lib LibResource
      fun find_resource_w = FindResourceW(module_handle : Void*, name : UInt16*, type : UInt16*) : Void*
      fun load_resource = LoadResource(module_handle : Void*, resource : Void*) : Void*
      fun lock_resource = LockResource(data : Void*) : UInt8*
      fun sizeof_resource = SizeofResource(module_handle : Void*, resource : Void*) : UInt32
    end
  {% end %}

  # 実行ファイルのリソースからドライバのファイルを読む Bundle 実装。
  #
  # ファイルは scripts/build.ps1 が RCDATA として埋める。ドライバをビルドせずに本体だけをビルドした場合は
  # 埋まっておらず、そのときは nil を返す。
  #
  # 配布物から取ってくるのではなく本体へ埋めてあるのは、本体と同じ版のドライバを必ず持てるからである。
  # 自動更新は実行ファイルだけを入れ替えるので、そこにドライバが入っていれば、更新のたびに付いてくる。
  class ResourceBundle < Bundle
    # RT_RCDATA
    RESOURCE_TYPE = 10

    # リソースの ID と、書き出す先。ID は scripts/build.ps1 が書く値と揃える。
    ENTRIES = {
      101 => "#{NAME}/bin/win64/driver_#{NAME}.dll",
      102 => "#{NAME}/driver.vrdrivermanifest",
      103 => "OPENVR-LICENSE.txt",
    }

    @loaded = false
    @files : Array(BundledFile)?

    # 読むのは 1 回だけにする。実行ファイルの中身は、走っている間は変わらない。
    def files : Array(BundledFile)?
      return @files if @loaded

      @loaded = true
      @files = load
    end

    # 1 つでも欠けていれば、持っていないものとして扱う。欠けた一式を書き出すと、読み込めないドライバを登録することになる。
    private def load : Array(BundledFile)?
      files = [] of BundledFile
      ENTRIES.each do |id, path|
        content = read(id)
        return nil unless content

        files << BundledFile.new(path, content)
      end
      files
    end

    private def read(id : Int32) : Bytes?
      {% if flag?(:windows) %}
        # 名前の代わりに数値の ID を渡すときは、ポインタの値として渡す（MAKEINTRESOURCE）。
        name = Pointer(UInt16).new(id.to_u64)
        type = Pointer(UInt16).new(RESOURCE_TYPE.to_u64)
        resource = LibResource.find_resource_w(Pointer(Void).null, name, type)
        return nil if resource.null?

        data = LibResource.load_resource(Pointer(Void).null, resource)
        return nil if data.null?

        pointer = LibResource.lock_resource(data)
        size = LibResource.sizeof_resource(Pointer(Void).null, resource)
        return nil if pointer.null? || size == 0

        # リソースは実行ファイルの写しを指している。書き換えられない領域なので、複製して返す。
        Bytes.new(size.to_i) { |index| pointer[index] }
      {% else %}
        nil
      {% end %}
    end
  end
end
