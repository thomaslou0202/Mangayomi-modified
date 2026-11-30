import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/utils/chapter_recognition.dart';

void main() {
  final recognition = ChapterRecognition();
  (int, double?) parse(String name) =>
      recognition.rawSeasonAndNumber('書名', name);

  test('chapters counted in Chinese numerals get their number', () {
    expect(parse('第一章 排版元素'), (0, 1.0));
    expect(parse('第十二話'), (0, 12.0));
    expect(parse('第二十章'), (0, 20.0));
    expect(parse('第一百零五章 決戰'), (0, 105.0));
    expect(parse('第一千二百三十四回'), (0, 1234.0));
    expect(parse('第两万章'), (0, 20000.0));
  });

  test('full-width digits and plain digits', () {
    expect(parse('第１２章'), (0, 12.0));
    expect(parse('第3章'), (0, 3.0));
  });

  test('a volume is not the chapter; a season is the season', () {
    expect(parse('第二卷 第三章'), (0, 3.0));
    expect(parse('第二季 第5集'), (2, 5.0));
  });

  test('existing notations are unchanged', () {
    expect(parse('Chapter 10'), (0, 10.0));
    expect(parse('Vol.2 Ch.15.5'), (0, 15.5));
    expect(parse('Prologue'), (0, null));
  });
}
