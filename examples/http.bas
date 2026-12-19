' HTTP and URL demo (requires internet)
DIM r = URL.GET("https://example.com")
PRINT "status: ${r.status}"
PRINT "content-type: ${r.headers["content-type"]}"
PRINT "body bytes: ${r.body.LENGTH}"

DIM p = URL.PARSE("https://example.com:8443/path/page?q=hello")
PRINT "scheme=${p.scheme} host=${p.host} port=${p.port} path=${p.path} query=${p.query}"

PRINT URL.ENCODE("hello world & more")
PRINT URL.DECODE("a%20b%2Bc")

TRY
    DIM bad = URL.GET("https://nonexistent.invalid")
CATCH err
    PRINT "caught: ${err.MESSAGE}"
END TRY
