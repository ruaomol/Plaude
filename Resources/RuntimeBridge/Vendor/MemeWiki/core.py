"""Framework-independent host of unchanged MemeWiki lookup/formatting methods.

Adapted from in1t1a1/astrbot_plugin_memewiki, MIT, pinned in SOURCE.json.
Only imports, class construction and host dependencies are adapted. AstrBot,
WebUI, image cards and scheduled crawlers are not needed by native voice calls.
"""
import html as htmllib
import logging
import re
import sqlite3
from pathlib import Path
from typing import Any

logger = logging.getLogger(__name__)


class MemeWikiCore:
    def __init__(self, database):
        self._db_path = Path(database)
        self._bundled_db_path = self._db_path
        self._db_conn = None
        self._titles = {}

    @staticmethod
    def _html_to_text(raw: str) -> str:
        s = re.sub(r"<h2[^>]*>", "\n## ", raw or "", flags=re.I)
        s = re.sub(r"<li[^>]*>", "\n- ", s, flags=re.I)
        s = re.sub(r"</p>|<br\s*/?>", "\n", s, flags=re.I)
        s = re.sub(r"<[^>]+>", "", s)
        s = htmllib.unescape(s)
        s = re.sub(r"[ \t]+", " ", s)
        s = re.sub(r"\n{3,}", "\n\n", s)
        return s.strip()

    def _db(self):
        """按需打开 memes.db：优先 plugin_data 里用户同步过的，其次插件自带的只读快照。"""
        if self._db_conn is not None:
            return self._db_conn

        db_path = None
        if self._db_path.exists():
            db_path = self._db_path
        elif self._bundled_db_path.exists():
            db_path = self._bundled_db_path
        if db_path is None:
            return None

        try:
            conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True, check_same_thread=False)
            count = conn.execute("SELECT value FROM meta WHERE key='count'").fetchone()
            built = conn.execute("SELECT value FROM meta WHERE key='built_at'").fetchone()
            self._db_conn = conn
            logger.info(f"[memewiki] 词库 {count[0] if count else '?'} 条"
                        f"（生成于 {built[0] if built else '?'}，来自 {db_path}）")
            return conn
        except Exception as exc:  # noqa: BLE001
            logger.warning(f"[memewiki] 打开词库失败: {exc}")
            return None

    def _local_match(self, query: str) -> str | None:
        """只认完整梗名：消息里必须出现完整标题，反过来（消息是标题前缀）不算。

        例：「你是什么」不能命中「你是什么冠军」；「你说你是什么冠军」可以。
        """
        q = (query or "").strip()
        if not q:
            return None

        conn = self._db()
        if conn is not None:
            try:
                row = conn.execute("SELECT title FROM memes WHERE title = ?", (q,)).fetchone()
                if row:
                    return row[0]
                row = conn.execute(
                    "SELECT title FROM memes WHERE instr(?, title) > 0 "
                    "ORDER BY length(title) DESC LIMIT 1",
                    (q,),
                ).fetchone()
                return row[0] if row else None
            except Exception as exc:  # noqa: BLE001
                logger.warning(f"[memewiki] 查词库失败: {exc}")
                return None

        if not self._titles:
            return None
        if q in self._titles:
            return q
        best = None
        for title in self._titles:
            if len(title) >= 2 and title in q:
                if best is None or len(title) > len(best):
                    best = title
        return best

    def _db_row_data(self, row) -> dict[str, Any]:
        title, slug, tags, usage, origin, other, summary = row
        usage = usage or ""
        origin = origin or ""
        if not usage and not origin:
            other = other or summary or ""
        return {
            "title": title,
            "tags": [t for t in (tags or "").split("、") if t],
            "usage": usage,
            "origin": origin,
            "other": other or "",
            "note": "",
            "extra": [],
            "slug": slug or "",
        }

    @staticmethod
    def _clip(s: str, n: int) -> str:
        s = (s or "").strip()
        return s[:n] + "…" if len(s) > n else s

    def _entry_data(self, item: dict, q: str, note: str = "",
                    extra_titles: list[str] | None = None) -> dict[str, Any]:
        body = self._html_to_text(item.get("content_html") or "") or (item.get("summary") or "")
        sections = self._split_sections(body)
        usage = sections.get("usage") or ""
        origin = sections.get("origin") or ""
        other = sections.get("other") or ""
        if not usage and not origin:
            other = body
        return {
            "title": item.get("title") or q,
            "tags": [str(t) for t in (item.get("tags") or [])],
            "usage": usage.strip(),
            "origin": origin.strip(),
            "other": other.strip(),
            "note": (note or "").strip(),
            "extra": extra_titles or [],
            "slug": item.get("slug", ""),
        }

    def _entry_text(self, data: dict, for_llm: bool = True) -> str:
        lines = [f"【梗百科】{data['title']}"]
        if data["note"]:
            lines.append(data["note"])
        if data["tags"]:
            lines.append("标签：" + "、".join(data["tags"]))

        if for_llm:
            # 给模型看：用法在前，方便直接接梗
            if data["usage"]:
                head = "【含义】" if data.get("custom") else "【怎么用 / 怎么接】"
                lines.append(head + "\n" + self._clip(data["usage"], 600))
            if data["origin"]:
                lines.append("【出处（仅用于理解，别照搬）】\n" + self._clip(data["origin"], 450))
        else:
            # 给用户看：先来源，后用法
            if data["origin"]:
                lines.append("【来源】\n" + self._clip(data["origin"], 450))
            if data["usage"]:
                head = "【含义】" if data.get("custom") else "【用法】"
                lines.append(head + "\n" + self._clip(data["usage"], 600))

        if data["other"]:
            lines.append(self._clip(data["other"], 400))
        if data["extra"]:
            lines.append("同批检索到的其它相关词条：" + "、".join(data["extra"]))
        lines.append(data.get("custom") or f"cnmeme.wiki/词条/{data['slug']}")
        return "\n".join(lines)

    @staticmethod
    def _split_sections(text: str) -> dict[str, str]:
        """把词条正文按小标题拆开，分出「用法」「出处」「其它」。"""
        parts = re.split(r"\n##\s*", "\n" + (text or ""))
        usage, origin, other = [], [], []
        for part in parts:
            part = part.strip()
            if not part:
                continue
            head, _, rest = part.partition("\n")
            head = head.strip()
            if any(k in head for k in ("用法", "怎么用", "如何用", "例句", "接梗")):
                usage.append(rest.strip() or head)
            elif any(k in head for k in ("来源", "出处", "背景", "起源", "介绍")):
                origin.append(rest.strip() or head)
            else:
                other.append((head + "\n" + rest).strip() if rest else head)
        return {
            "usage": "\n".join(usage).strip(),
            "origin": "\n".join(origin).strip(),
            "other": "\n".join(other).strip(),
        }
