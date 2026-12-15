import unittest
from unittest.mock import Mock, patch
from types import SimpleNamespace
from viera import TV, Failure, KEYS, parse_ui, media, action, execute


class Tests(unittest.TestCase):
    def setUp(self):
        self.tv = TV("192.168.1.100:5555", 1)

    def test_hidden(self):
        self.tv.run = Mock(return_value=b"")
        self.tv.status = Mock(return_value={"package":"tv"})
        result = self.tv.observe("inspect")
        self.assertEqual(result["image_error"],"zero_bytes")
        self.assertEqual(result["ui_error"],"no_ui")
        self.assertEqual(result["package"],"tv")

    def test_row(self):
        data = b"""<hierarchy><node package="p" resource-id="p:id/tv_content_date" bounds="[2,50][5,100]" text="1/1"/>
        <node resource-id="p:id/tv_content_title" bounds="[5,50][20,100]" text="A" selected="true"/>
        <node resource-id="p:id/tv_content_title" bounds="[5,100][20,150]" text="B" selected="false"/>
        <node password="true" text="hidden"/></hierarchy>UI hierchary dumped"""
        ui = parse_ui(data)
        self.assertEqual(ui["recordings"],[dict(title="A",date="1/1",selected=True),dict(title="B",selected=False)])
        self.assertNotIn("hidden",str(ui))

    def test_epg_not_enough(self):
        data = b'<hierarchy><node resource-id="epgjp_layer"/><node resource-id="programs_title" text="Now"/></hierarchy>'
        self.assertEqual(parse_ui(data)["broadcast"],dict(title="Now"))

    def test_inactive(self):
        raw = "package=a\n active=false\n state=PlaybackState {state=3, position=1, speed=1.0}\n package=b\n active=true\n state=PlaybackState {state=2, position=4, speed=0.0}"
        self.assertFalse(media(raw,"a"))
        self.assertEqual(media(raw,"b")[0]["state"],"paused")

    def test_overlay(self):
        self.tv.shell=Mock(return_value="mCurrentFocus=Window{x u0 overlay/.Dialog}\nmResumedActivity: ActivityRecord{x u0 player/.Main t3}")
        self.assertEqual(self.tv.status()["package"],"overlay")

    def test_reconnect(self):
        self.tv.run=Mock(side_effect=[Failure("offline"),b"connected",b"device"])
        self.tv.connect()
        self.assertEqual(self.tv.run.call_args_list[1].args,("connect",self.tv.target))

    def test_no_replay(self):
        self.tv.run=Mock(side_effect=[b"device",Failure("timeout")])
        out={}
        with patch("viera.TV",return_value=self.tv),self.assertRaises(Failure):
            execute(SimpleNamespace(target=self.tv.target,timeout=1,command="select",arg=None),out)
        self.assertEqual(self.tv.run.call_count,2)
        self.assertEqual(out["delivery"],"unknown")

    def test_scope(self):
        with self.assertRaises(Failure):
            TV("8.8.8.8:5555",1)
        for bad in ("volume","delete","record","settings"):
            with self.assertRaises(Failure):
                action(bad,None)
        self.assertFalse(set(KEYS.values()) & {24,25,164})
        self.assertNotIn(";",action("search","あ'; foo"))

    def test_truncated(self):
        self.tv.run=Mock(return_value=b"\x89PNG\r\n\x1a\n")
        with self.assertRaises(Failure):
            self.tv.screenshot()
