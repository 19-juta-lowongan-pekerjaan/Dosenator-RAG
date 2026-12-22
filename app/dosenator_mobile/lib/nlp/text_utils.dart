// Indonesian text utilities: normalisation of chat Indonesian (slang, WA
// formatting), stopwords and a light stemmer for lexical retrieval (BM25).

/// Informal / slang spellings seen in class chats -> standard form.
const Map<String, String> slangMap = {
  'pa': 'pak', 'bpk': 'bapak', 'ibu2': 'ibu-ibu', 'gk': 'tidak', 'ga': 'tidak', 'gak': 'tidak',
  'nggak': 'tidak', 'ngga': 'tidak', 'enggak': 'tidak', 'tdk': 'tidak', 'tak': 'tidak',
  'yg': 'yang', 'dgn': 'dengan', 'dg': 'dengan', 'utk': 'untuk', 'u/': 'untuk', 'sy': 'saya',
  'sya': 'saya', 'aku': 'saya', 'krn': 'karena', 'karna': 'karena', 'tp': 'tapi', 'tpi': 'tapi',
  'sdh': 'sudah', 'udh': 'sudah', 'udah': 'sudah', 'dah': 'sudah', 'blm': 'belum', 'blum': 'belum',
  'bsk': 'besok', 'besuk': 'besok', 'dl': 'dulu', 'dlu': 'dulu', 'jg': 'juga', 'jga': 'juga',
  'aja': 'saja', 'gmn': 'bagaimana', 'gimana': 'bagaimana', 'kpn': 'kapan', 'dmn': 'di mana',
  'trs': 'terus', 'sm': 'sama', 'bgt': 'banget', 'mksh': 'terima kasih', 'makasih': 'terima kasih',
  'trims': 'terima kasih', 'thx': 'terima kasih', 'tks': 'terima kasih', 'kak': 'kakak',
  'dberikan': 'diberikan', 'dikasih': 'diberikan', 'mhs': 'mahasiswa', 'dosen2': 'dosen-dosen',
  'pertemuan2': 'pertemuan-pertemuan', 'tgl': 'tanggal', 'jm': 'jam', 'mgg': 'minggu',
  'skrg': 'sekarang', 'skrng': 'sekarang', 'lg': 'lagi', 'lgi': 'lagi', 'bs': 'bisa', 'bsa': 'bisa',
  'hrs': 'harus', 'msh': 'masih', 'klo': 'kalau', 'kalo': 'kalau', 'kl': 'kalau', 'jd': 'jadi',
  'jdi': 'jadi', 'dpt': 'dapat', 'org': 'orang', 'pd': 'pada', 'spt': 'seperti', 'sbg': 'sebagai',
  'ttg': 'tentang', 'bbrp': 'beberapa', 'smua': 'semua', 'sdg': 'sedang', 'lbh': 'lebih',
  'mnt': 'menit', 'dpn': 'depan', 'ok': 'oke', 'okey': 'oke', 'okay': 'oke', 'pls': 'tolong',
  'tlg': 'tolong', 'mohon2': 'mohon', 'assalamualaikum': 'assalamualaikum', 'wr': 'wr', 'wb': 'wb',
};

const Set<String> stopwords = {
  'ada', 'adalah', 'agar', 'akan', 'aku', 'anda', 'apa', 'apakah', 'atas', 'atau', 'bagaimana',
  'bagi', 'bahwa', 'baik', 'banget', 'banyak', 'beberapa', 'begitu', 'belum', 'benar', 'berapa',
  'bisa', 'boleh', 'bukan', 'cuma', 'dalam', 'dan', 'dari', 'dengan', 'di', 'dia', 'dimana',
  'dong', 'dulu', 'harus', 'hanya', 'ini', 'itu', 'ia', 'jadi', 'jika', 'juga', 'kah', 'kalau',
  'kami', 'kamu', 'kan', 'kapan', 'karena', 'ke', 'kenapa', 'kita', 'lagi', 'lah', 'lebih', 'maka',
  'masih', 'mau', 'mereka', 'mohon', 'nya', 'oleh', 'pada', 'para', 'pun', 'saat', 'saja', 'sama',
  'sampai', 'satu', 'saya', 'se', 'sebagai', 'sebelum', 'sedang', 'sehingga', 'sejak', 'semua',
  'seperti', 'sudah', 'supaya', 'tapi', 'tentang', 'terhadap', 'tersebut', 'tetapi', 'tidak',
  'toh', 'untuk', 'yaitu', 'yakni', 'yang', 'ya', 'yah', 'nih', 'sih', 'deh', 'kok', 'oke', 'pak',
  'bapak', 'bu', 'ibu', 'kak', 'kakak', 'teman', 'teman-teman', 'izin', 'terima', 'kasih',
  'selamat', 'pagi', 'siang', 'sore', 'malam', 'assalamualaikum', 'wr', 'wb', 'mas', 'mbak', 'the',
  'of', 'and', 'to', 'a', 'in', 'is', 'tolong', 'coba', 'menjadi', 'merupakan', 'dapat', 'antara',
  'secara', 'serta', 'setiap', 'tiap', 'lain', 'hal', 'suatu', 'sesuatu',
};

final RegExp _waFormat = RegExp(r'(?<![\w*_~])[*_~]{1,3}([^*_~\n]+?)[*_~]{1,3}(?![\w*_~])');
final RegExp _emoji = RegExp(
    r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}\u{200D}\u{20E3}\u{E0020}-\u{E007F}]',
    unicode: true);
final RegExp _spaces = RegExp(r'[ \t\u00a0\u202f]+');

/// Normalises informal chat text for indexing and for the model prompt:
/// strips WhatsApp formatting and emoji, fixes common slang and typos.
String normalizeChatText(String text) {
  var s = text.replaceAll('\r', '');
  s = s.replaceAllMapped(_waFormat, (m) => m.group(1)!);
  s = s.replaceAll('```', '');
  s = s.replaceAll(_emoji, ' ');
  s = s.replaceAllMapped(RegExp(r"[A-Za-z0-9/]+", unicode: true), (m) {
    final w = m.group(0)!;
    final r = slangMap[w.toLowerCase()];
    if (r == null) return w;
    // keep a leading capital
    return w[0] == w[0].toUpperCase() && w[0] != w[0].toLowerCase()
        ? r[0].toUpperCase() + r.substring(1)
        : r;
  });
  s = s.replaceAll(RegExp(r'([!?.])\1{2,}'), r'$1');
  s = s.split('\n').map((l) => l.replaceAll(_spaces, ' ').trim()).where((l) => l.isNotEmpty).join('\n');
  return s;
}

/// Lowercase word tokens (letters/digits), used by BM25 and keyword logic.
List<String> wordTokens(String text) => RegExp(r"[a-z0-9]+(?:-[a-z0-9]+)*", unicode: true)
    .allMatches(text.toLowerCase())
    .map((m) => m.group(0)!)
    .toList();

/// Light rule-based Indonesian stemmer (particles, possessives, common
/// affixes). Not a full Nazief–Adriani, but applied the same way to the query
/// and the documents, which is what lexical matching needs.
String stemId(String w) {
  if (w.length <= 4 || RegExp(r'\d').hasMatch(w)) return w;
  var s = w;
  for (final suf in const ['lah', 'kah', 'tah', 'pun']) {
    if (s.endsWith(suf) && s.length - suf.length >= 4) {
      s = s.substring(0, s.length - suf.length);
      break;
    }
  }
  for (final suf in const ['nya', 'ku', 'mu']) {
    if (s.endsWith(suf) && s.length - suf.length >= 4) {
      s = s.substring(0, s.length - suf.length);
      break;
    }
  }
  for (final suf in const ['kan', 'an', 'i']) {
    if (s.endsWith(suf) && s.length - suf.length >= 4) {
      s = s.substring(0, s.length - suf.length);
      break;
    }
  }
  const prefixes = [
    'meng', 'meny', 'mem', 'men', 'me', 'peng', 'peny', 'pem', 'pen', 'per', 'pe', //
    'ber', 'be', 'ter', 'te', 'di', 'ke', 'se',
  ];
  for (final pre in prefixes) {
    if (s.startsWith(pre) && s.length - pre.length >= 4) {
      s = s.substring(pre.length);
      break;
    }
  }
  return s;
}

/// Index terms: tokens without stopwords, stemmed.
List<String> indexTerms(String text) =>
    wordTokens(text).where((t) => t.length > 1 && !stopwords.contains(t)).map(stemId).toList();

/// Keywords for a web search: content words in their original form.
List<String> keywords(String text, {int max = 6}) {
  final seen = <String>{};
  final out = <String>[];
  for (final t in wordTokens(normalizeChatText(text))) {
    if (t.length < 3 || stopwords.contains(t) || const {'jelaskan', 'jelasin', 'maksud', 'artinya', 'pengertian', 'contoh', 'contohnya', 'bagaimana', 'gimana',
          'mengapa', 'kenapa', 'jawab', 'singkat', 'beda', 'bedanya', 'perbedaan', 'sih', 'dong', 'tolong', 'apakah'}.contains(t)) {
      continue;
    }
    if (seen.add(t)) out.add(t);
    if (out.length >= max) break;
  }
  return out;
}

/// Rough token estimate for the RWKV World tokenizer on Indonesian text
/// (about 1.6 tokens per word). Used for chunk sizing without the model.
int estimateTokens(String text) => (wordTokens(text).length * 1.6).ceil();
