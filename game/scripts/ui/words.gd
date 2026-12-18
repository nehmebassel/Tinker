class_name Words
## Small wording helpers for counts shown to players ("1 level", "3 levels").


static func count(n: int, word: String) -> String:
	return "%d %s%s" % [n, word, "" if n == 1 else "s"]
