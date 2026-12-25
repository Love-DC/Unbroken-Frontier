extends SceneTree
const Text = preload("res://scripts/ui/player_text.gd")
const SPEC = {
	"en": ["Food %d%%", "Food %d%% · very hungry", "Looking for food"],
	"zh_CN": ["饱食 %d%%", "饱食 %d%% · 很饿", "正在寻找食物"],
	"zh_TW": ["飽食 %d%%", "飽食 %d%% · 很餓", "正在尋找食物"],
	"fr": ["Nourriture %d%%", "Satiété %d%% · très faim", "Recherche de nourriture"]}
var total:=0
var good:=0
func verify(ok:bool, tag:String) -> void:
	total+=1
	if ok: good+=1
	else: print("FAIL ",TranslationServer.get_locale()," ",tag)
func _initialize() -> void:
	for lang in SPEC:
		TranslationServer.set_locale(lang)
		var s:Array=SPEC[lang]; var r:Dictionary={"food":16.0,"health":100.0,"state":"idle","seeking_food":true,"reason":"looking for food"}
		for pair in [[16.0,16,false],[15.01,16,false],[15.0,15,true],[14.0,14,true],[0.0,0,true]]:
			r.food=pair[0]
			var expect:String=s[1 if pair[2] else 0] % pair[1]
			verify(Text.colonist_food_status(r)==expect,"boundary %s" % pair[0])
		r.food=14.0
		verify(Text.colonist_detail(r)==s[2],"still looking")
		r.reason="no reachable known food"
		verify(Text.colonist_detail(r)==str(TranslationServer.translate("no reachable known food")) and Text.colonist_food_status(r)==s[1]%14,"blocked reason coexists")
		r.food=16.0
		verify(Text.colonist_food_status(r)==s[0]%16,"recovery clears warning")
		r.food=40.0; r.seeking_food=false
		verify(Text.colonist_food_status(r)==str(TranslationServer.translate("Food %d%% · seeks food at %d%%"))%[40,30],"normal seek line")
		r.food=0.0; r.health=0.0; r.state="dead"
		verify(Text.colonist_food_status(r)==s[0]%0,"dead: no active hunger notice")
	print("UF_FOOD_WARNING_TEXT %d/%d"%[good,total]); quit(0 if good==40 and total==40 else 1)
