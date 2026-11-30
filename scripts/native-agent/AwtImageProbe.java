import java.awt.Color;
import java.awt.GradientPaint;
import java.awt.Graphics2D;
import java.awt.RenderingHints;
import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.util.Iterator;
import javax.imageio.IIOImage;
import javax.imageio.ImageIO;
import javax.imageio.ImageReadParam;
import javax.imageio.ImageReader;
import javax.imageio.ImageWriteParam;
import javax.imageio.ImageWriter;
import javax.imageio.stream.ImageInputStream;
import javax.imageio.stream.ImageOutputStream;

/**
 * [pmart-native] Native 추적 에이전트용 — product-content·review·storefront 의 JpegResizer·ImageProbe 가 하는 일(ImageIO 머리말 읽기,
 * 줄여 읽기, Graphics2D 로 줄이기, JPEG 품질 지정 쓰기)을 PNG·JPEG·GIF·BMP 입력으로 그대로 돈다. 백엔드 코드는 고치지 않는다.
 * 사용: scripts/native-agent/awt-agent.sh (JNI·리플렉션·리소스 설정을 native-config/<앱>/ 에 만든다)
 */
public class AwtImageProbe {
  public static void main(String[] args) throws Exception {
    BufferedImage src = new BufferedImage(1600, 1200, BufferedImage.TYPE_INT_RGB);
    Graphics2D g0 = src.createGraphics();
    g0.setPaint(new GradientPaint(0, 0, Color.ORANGE, 1600, 1200, Color.BLUE));
    g0.fillRect(0, 0, 1600, 1200);
    g0.dispose();
    for (String fmt : new String[] {"png", "jpeg", "gif", "bmp"}) {
      ByteArrayOutputStream b = new ByteArrayOutputStream();
      ImageIO.write(src, fmt, b);
      byte[] bytes = b.toByteArray();
      size(bytes);
      byte[] out = shrink(bytes, 400);
      System.out.println(fmt + " " + bytes.length + " -> " + (out == null ? "null" : out.length));
    }
  }

  static int[] size(byte[] bytes) throws Exception {
    try (ImageInputStream in = ImageIO.createImageInputStream(new ByteArrayInputStream(bytes))) {
      Iterator<ImageReader> readers = ImageIO.getImageReaders(in);
      ImageReader r = readers.next();
      try {
        r.setInput(in, true, true);
        return new int[] {r.getWidth(0), r.getHeight(0)};
      } finally {
        r.dispose();
      }
    }
  }

  static byte[] shrink(byte[] original, int width) throws Exception {
    BufferedImage src;
    try (ImageInputStream in = ImageIO.createImageInputStream(new ByteArrayInputStream(original))) {
      ImageReader r = ImageIO.getImageReaders(in).next();
      try {
        r.setInput(in, true, true);
        ImageReadParam param = r.getDefaultReadParam();
        int step = Math.max(1, r.getWidth(0) / (width * 2));
        if (step > 1) {
          param.setSourceSubsampling(step, step, 0, 0);
        }
        src = r.read(0, param);
      } finally {
        r.dispose();
      }
    }
    int height = Math.max(1, Math.round((float) src.getHeight() * width / src.getWidth()));
    BufferedImage cur = src;
    while (cur.getWidth() / 2 >= width) {
      cur = draw(cur, cur.getWidth() / 2, Math.max(1, cur.getHeight() / 2), RenderingHints.VALUE_INTERPOLATION_BILINEAR);
    }
    BufferedImage out = draw(cur, width, height, RenderingHints.VALUE_INTERPOLATION_BICUBIC);
    try (ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        ImageOutputStream ios = ImageIO.createImageOutputStream(bytes)) {
      ImageWriter writer = ImageIO.getImageWritersByFormatName("jpeg").next();
      try {
        ImageWriteParam p = writer.getDefaultWriteParam();
        p.setCompressionMode(ImageWriteParam.MODE_EXPLICIT);
        p.setCompressionQuality(0.82f);
        writer.setOutput(ios);
        writer.write(null, new IIOImage(out, null, null), p);
      } finally {
        writer.dispose();
      }
      ios.flush();
      return bytes.toByteArray();
    }
  }

  static BufferedImage draw(BufferedImage in, int w, int h, Object interpolation) {
    BufferedImage dst = new BufferedImage(w, h, BufferedImage.TYPE_INT_RGB);
    Graphics2D g = dst.createGraphics();
    try {
      g.setColor(Color.WHITE);
      g.fillRect(0, 0, w, h);
      g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, interpolation);
      g.setRenderingHint(RenderingHints.KEY_RENDERING, RenderingHints.VALUE_RENDER_QUALITY);
      g.drawImage(in, 0, 0, w, h, null);
    } finally {
      g.dispose();
    }
    return dst;
  }
}
