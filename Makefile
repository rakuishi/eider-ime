# "inputmethod" を含まない識別子は、macOS に入力ソースとして認識されない（macOS 27.3 で確認）
BUNDLE_ID := com.rakuishi.inputmethod.EiderIME
APP := build/EiderIME.app
INSTALLED_APP := $(HOME)/Library/Input Methods/EiderIME.app
# 開発用の証明書があれば使い、無ければこの Mac だけで動く署名（-）にする
SIGN := $(or $(shell security find-identity -v -p codesigning | awk '/Apple Development/ { print $$2; exit }'),-)

.PHONY: build install uninstall dictionary model convert bench test try clean

# リリースビルドして build/EiderIME.app を組み立て、署名する
# --options runtime（Hardened Runtime）は、ほかのプログラムに差し込まれて入力を読まれるのを防ぐ
build: build/eider.dic build/sentence.model
	swift build -c release --product EiderIME
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp "$$(swift build -c release --show-bin-path)/EiderIME" $(APP)/Contents/MacOS/
	cp App/EiderIcon.pdf build/eider.dic build/sentence.model $(APP)/Contents/Resources/
	cp THIRD_PARTY_LICENSES.txt $(APP)/Contents/Resources/
	cp -R App/ja.lproj App/en.lproj $(APP)/Contents/Resources/
	sed 's/__BUNDLE_ID__/$(BUNDLE_ID)/g' App/Info.plist > $(APP)/Contents/Info.plist
	sed 's/__BUNDLE_ID__/$(BUNDLE_ID)/g' App/EiderIME.entitlements > build/EiderIME.entitlements
	sed -i '' 's/__BUNDLE_ID__/$(BUNDLE_ID)/g' $(APP)/Contents/Resources/*.lproj/InfoPlist.strings
	plutil -lint -s $(APP)/Contents/Info.plist build/EiderIME.entitlements $(APP)/Contents/Resources/*.lproj/InfoPlist.strings
	codesign --force --options runtime --sign "$(SIGN)" --entitlements build/EiderIME.entitlements $(APP)
	@echo "Built $(APP)"

# 登録と確認に使う小さなプログラム
build/tools/%: scripts/%.swift
	mkdir -p build/tools
	swiftc -O $< -o $@

# 入れ替えてから古いプロセスを終わらせる（先に終わらせると、古いほうがまた起動してしまう）。
# 登録が macOS に反映されるまで数秒かかることがあるので、認識されるまで繰り返す。
# 初回はログインし直すまで、macOS が IME を自動で起動できず、一覧からも消えることがある（macOS 27.3 で確認）
install: build build/tools/register build/tools/list-input-source
	mkdir -p "$(HOME)/Library/Input Methods"
	rm -rf "$(INSTALLED_APP)"
	ditto $(APP) "$(INSTALLED_APP)"
	-pkill -x -U "$$(id -u)" EiderIME
	@for i in 1 2 3 4 5 6 7 8; do \
		build/tools/register "$(INSTALLED_APP)" 2>/dev/null || exit 1; \
		sleep 1; \
		if build/tools/list-input-source 2>/dev/null; then \
			open -g "$(INSTALLED_APP)"; echo "Installed $(INSTALLED_APP)"; \
			echo "初めて入れたときは、ログアウトしてログインし直してください"; exit 0; \
		fi; \
	done; \
	echo "macOS にまだ認識されていません。ログアウトしてログインし直してください" >&2; exit 1

# 先に「システム設定 > キーボード > 入力ソース」から EiderIME を外しておく
uninstall:
	rm -rf "$(INSTALLED_APP)"
	-pkill -x -U "$$(id -u)" EiderIME

# Mozc の公開辞書（約 100MB）を取得する
build/mozc/.fetched: scripts/fetch-mozc.sh scripts/mozc.sha256
	scripts/fetch-mozc.sh

# 辞書ファイルを作る
build/eider.dic: build/mozc/.fetched $(wildcard Sources/DictionaryBuilder/*) Sources/KanaKanjiCore/DictionaryFormat.swift Sources/KanaKanjiCore/KanaCode.swift
	swift build -c release --product DictionaryBuilder
	gzip -dc Sources/DictionaryBuilder/collocations.tsv.gz > build/collocations.tsv
	"$$(swift build -c release --show-bin-path)/DictionaryBuilder" build/mozc build/collocations.tsv build/eider.dic
dictionary: build/eider.dic

# 候補を選ぶモデル（約 8MB）を取得する
build/sentence.model: scripts/fetch-model.sh
	scripts/fetch-model.sh
model: build/sentence.model

# 読みを 1 行ずつ打って変換を試す（Ctrl+D で終わる）
convert: build/eider.dic build/sentence.model
	@swift build -c release --product ConvertTool > /dev/null
	@"$$(swift build -c release --show-bin-path)/ConvertTool" build/eider.dic

# 変換の速さ・メモリ・精度を測る
bench: build/eider.dic build/sentence.model
	swift build -c release --product ConvertTool
	"$$(swift build -c release --show-bin-path)/ConvertTool" build/eider.dic --bench
	"$$(swift build -c release --show-bin-path)/ConvertTool" build/eider.dic --eval build/mozc/evaluation.tsv

# 中核ロジック（KanaKanjiCore）のテスト
test: build/eider.dic build/sentence.model
	swift test

# 小さなウィンドウで実際に入力してみる（数秒で閉じ、入力ソースは元に戻る）
try: build/tools/try-input
	build/tools/try-input 2>/dev/null

clean:
	rm -rf .build build
