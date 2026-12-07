# Fondos en video (1.mp4 a 5.mp4)

- Los cinco vídeos originales están en `ThreeOneOSFive/VideoBackgrounds/` y se incluyen en el bundle mediante una referencia de carpeta de Xcode.
- Los menús con selector de Fondo 1–5 usan el MP4 correspondiente con AVQueuePlayer y AVPlayerLooper.
- En el menú de ingreso de key se reproduce el **video 5.mp4**.
- Se conserva **Fondo 5** entre las opciones del menú de selección.
- Los videos se reproducen en silencio y de forma continua, sin controles.
- Las miniaturas de cada opción se extrajeron del vídeo correspondiente para que el selector refleje los fondos nuevos.
- Se mantuvieron los controles y la lógica de keys, patches y otras pantallas.
- Requiere compilar con Xcode en macOS; no se realizó compilación de iOS en este entorno.
