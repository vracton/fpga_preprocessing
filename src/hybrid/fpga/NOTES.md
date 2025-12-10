For this checkpoint, I've implemented an image preprocessor which ingests a dynamic square image size, resizes via nearest neighbor scaling, adds letter boxing, and normalizes before sending the data back.

Next, I'll have to implement communication, either USB-UART or MIPI CSI-2, write some testbenches to test the code, and maybe change the resizing algorithm to bilinear scaling.